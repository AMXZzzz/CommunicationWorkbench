using System.Collections.Concurrent;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows.Threading;
using Workbench.SDK;

namespace Workbench.Host;

internal static partial class Program
{
    private static TextWriter output=null!;
    private static readonly ConcurrentDictionary<int,TaskCompletionSource<CommunicationResult>> Pending=new();
    private static int sequence;
    private static volatile Extension? extension;
    private static Dispatcher dispatcher=null!;
    private static volatile int stopping;
    // Flow the current hook across awaits, including ConfigureAwait(false). The
    private static readonly AsyncLocal<int> HookRoute=new();

    private static async Task<CommunicationResult> Request(object body)
    {
        Session.Stop.Token.ThrowIfCancellationRequested();
        var ticket=Interlocked.Increment(ref sequence);
        var task=new TaskCompletionSource<CommunicationResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        Pending[ticket]=task;
        try
        {
            Send(new {op="request",ticket,body,hook=HookRoute.Value});
            return await task.Task.WaitAsync(Session.Stop.Token).ConfigureAwait(false);
        }
        finally { Pending.TryRemove(ticket,out _); }
    }

    private static readonly ConcurrentDictionary<int,TaskCompletionSource<string>> Calls=new();
    private static async Task<string> Invoke(object body,CancellationToken cancellation)
    {
        using var linked=CancellationTokenSource.CreateLinkedTokenSource(Session.Stop.Token,cancellation);
        linked.Token.ThrowIfCancellationRequested();
        var ticket=Interlocked.Increment(ref sequence);
        var call=new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        Calls[ticket]=call;
        try
        {
            Send(new {op="invoke",ticket,body,hook=HookRoute.Value});
            return await call.Task.WaitAsync(linked.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!Session.Stop.IsCancellationRequested)
        {
            Send(new {op="cancelInvoke",ticket});
            throw;
        }
        finally { Calls.TryRemove(ticket,out _); }
    }

    private static void Receive()
    {
        try
        {
            while (Console.ReadLine() is {} line)
            {
                var packet=JsonSerializer.Deserialize<JsonElement>(line);
                var op=packet.Text("op");
                if (op=="stop")
                {
                    Interlocked.Exchange(ref stopping,1);
                    _=Session.Stop.CancelAsync();
                    dispatcher.InvokeAsync(Stop,DispatcherPriority.Send);
                    return;
                }
                if (op=="reply")
                {
                    if (Pending.TryGetValue(packet.GetProperty("ticket").GetInt32(),out var pending))
                    {
                        var result=Result(packet);
                        Notify(e=>Completed(e,result));
                        if (result.Success) pending.TrySetResult(result);
                        else pending.TrySetException(new CommunicationException(result));
                    }
                }
                else if (op=="return")
                {
                    if (Calls.TryGetValue(packet.GetProperty("ticket").GetInt32(),out var call))
                    {
                        if (packet.Text("code")=="") call.TrySetResult(packet.Text("value"));
                        else call.TrySetException(new WorkbenchException(packet.Text("code"),packet.Text("error")));
                    }
                }
                else if (op=="devices") UpdateDevices(packet.GetProperty("devices"));
                else if (op=="running") Session.Running=packet.GetProperty("ids").Deserialize<string[]>()!;
                else Deliver(packet,op,line.Length*2);
            }
        }
        catch (Exception e) { Console.Error.WriteLine(e.Message); }
        Environment.Exit(2); // Parent exited, including abrupt Qt shutdown.
    }

    private static void Dispatch(JsonElement p)
    {
        switch(p.Text("op"))
        {
            case "alarm": case "alarmCleared": {
                var alarm=p.GetProperty("alarm").Deserialize<Alarm>(Workspace.Json)!;
                using var timer=new Session.Timing(p.Text("op"));
                if (p.Text("op")=="alarm") extension?.OnAlarm(alarm);
                else extension?.OnAlarmCleared(alarm);
                break;
            }
            case "event":
                if (stopping==0) Events.Receive(p.Text("topic"),p.Text("valueType"),
                    JsonSerializer.Deserialize<JsonElement>(p.Text("payload")),
                    p.TryGetProperty("trace",out var trace) ? trace.GetInt64() : 0);
                break;
            case "frame": case "channelError":
                if (extension!=null && stopping==0) Reading(extension,p,p.Text("op"));
                break;
        }
    }

    private static async Task HandleService(JsonElement packet)
    {
        if (packet.TryGetProperty("hook",out var route)) HookRoute.Value=route.GetInt32();
        await Services.HandleAsync(packet);
    }

    private static async void Stop()
    {
        try
        {
            Business.Writer.TryComplete();
            await Task.WhenAll(consumer,Services.DrainAsync());
            foreach (var point in Variables.GetAll()) point.ClearHandlers();
            await Events.StopAsync();
            if (extension!=null)
            {
                Task shutdown;
                using (new Session.Timing(nameof(Extension.OnShutdownAsync))) shutdown=extension.OnShutdownAsync();
                await shutdown;
            }
        }
        catch (Exception e) { Send(new {op="log",level="ERR",message=e.ToString()}); }
        finally { dispatcher.InvokeShutdown(); }
    }

    private static async void Start(Type type)
    {
        try
        {
            ObserveOverrides(type);
            extension=(Extension)Activator.CreateInstance(type)!;
            consumer=Task.Run(ConsumeAsync);
            Task init;
            using (new Session.Timing(nameof(Extension.OnInitializeAsync))) init=extension.OnInitializeAsync();
            await init;
            if (stopping==0) Send(new {op="started",runtimeCatalog=type.Assembly.IsDefined(typeof(RuntimeCatalogAttribute),false)});
        }
        catch (Exception e)
        {
            if (stopping!=0) return;
            Send(new {op="log",level="ERR",message=e.ToString()});
            Environment.ExitCode=1;
            dispatcher.InvokeShutdown();
        }
    }

    [STAThread]
    internal static int Main(string[] args)
    {
        Console.InputEncoding=new UTF8Encoding(false);
        Console.OutputEncoding=new UTF8Encoding(false);
        output=Console.Out;
        Console.SetOut(Console.Error);
        try
        {
            var input=JsonSerializer.Deserialize<JsonElement>(Console.ReadLine()!);
            Send(new {op="hello",protocolVersion=ProtocolVersion});
            if (!input.TryGetProperty("protocolVersion",out var protocol) || protocol.GetInt32()!=ProtocolVersion)
                throw new InvalidDataException("C# 宿主通信协议不匹配，请同步升级工作台和扩展组件");
            if (args.Contains("--prune")) return Deployment.Prune(input);
            if (args.Contains("--inspect")) return Deployment.Inspect(input);
            using var lease=Deployment.Hold(input.Text("runtime"),input.Text("version"));
            Session.Send=Send;
            Session.OpenCache=OpenCache;
            Session.Request=Request;
            Session.Invoke=Invoke;
            Project.Name=input.Text("id");
            Project.Directory=input.Text("directory");
            DeviceCatalog.Load(input.GetProperty("devices"));
            if (input.TryGetProperty("lines",out var lines)) LineCatalog.Load(lines);
            Session.Running=input.GetProperty("running").Deserialize<string[]>()!;
            dispatcher=Dispatcher.CurrentDispatcher;
            new Thread(Receive) { IsBackground=true, Name="Workbench IPC" }.Start();
            if (input.TryGetProperty("debug",out var debug) && debug.GetBoolean())
            {
                Send(new {op="attach",pid=Environment.ProcessId});
                var deadline=Environment.TickCount64+60000;
                while (!System.Diagnostics.Debugger.IsAttached)
                {
                    if (stopping!=0) return 0;
                    if (Environment.TickCount64>deadline) throw new TimeoutException("等待 VS Code 调试器超时");
                    Thread.Sleep(50);
                }
                _=Task.Run(async () => {
                    while (System.Diagnostics.Debugger.IsAttached && stopping==0) await Task.Delay(250);
                    if(Interlocked.Exchange(ref stopping,1)==0)
                    {
                        await Session.Stop.CancelAsync();
                        await dispatcher.InvokeAsync(Stop,DispatcherPriority.Send);
                    }
                });
            }
            var entry=Deployment.Load(input);
            if (stopping!=0) return 0;
            dispatcher.InvokeAsync(()=>Start(entry));
            Dispatcher.Run();
            Environment.Exit(Environment.ExitCode);
            return Environment.ExitCode;
        }
        catch (Exception e)
        {
            Send(new {op="log",level="ERR",message=e.GetBaseException().Message});
            return 1;
        }
    }
}
