using System.Collections.Concurrent;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows.Threading;
using Workbench.SDK;

namespace Workbench.Host;

internal static class Program
{
    private static TextWriter output=null!;
    private static readonly ConcurrentDictionary<int,TaskCompletionSource<string>> Pending=new();
    private static int sequence;
    private static Extension? extension;
    private static Dispatcher dispatcher=null!;
    private static int stopping;

    internal static void Send(object packet) => output.WriteLine(JsonSerializer.Serialize(packet));

    private static async Task<string> Request(object body)
    {
        Session.Stop.Token.ThrowIfCancellationRequested();
        var ticket=Interlocked.Increment(ref sequence);
        var task=new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        Pending[ticket]=task;
        try
        {
            Send(new {op="request",ticket,body});
            return await task.Task.WaitAsync(Session.Stop.Token);
        }
        finally { Pending.TryRemove(ticket,out _); }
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
                        var error=packet.Text("error");
                        if (error.Length>0) pending.TrySetException(new InvalidOperationException(error));
                        else pending.TrySetResult(packet.Text("value"));
                    }
                }
                else if (op=="devices") DeviceCatalog.Load(packet.GetProperty("devices"));
                else if (op=="running") Session.Running=packet.GetProperty("ids").Deserialize<string[]>()!;
                else dispatcher.InvokeAsync(()=>Session.Callback(()=>Dispatch(packet)));
            }
        }
        catch (Exception e) { Console.Error.WriteLine(e.Message); }
        Environment.Exit(2); // Parent exited, including abrupt Qt shutdown.
    }

    private static void Dispatch(JsonElement p)
    {
        switch(p.Text("op"))
        {
            case "event": Events.Receive(p.Text("topic"),JsonSerializer.Deserialize<JsonElement>(p.Text("payload"))); break;
            case "reading": Variables.GetById(p.Text("key")).Update(p.GetProperty("value").GetString()); break;
            case "frame": ((RawChannel)Variables.GetById(p.Text("key"))).Frame(p.Text("text")); break;
        }
    }

    private static async void Stop()
    {
        try { if (extension!=null) await extension.OnStopAsync(); }
        catch (Exception e) { Send(new {op="log",level="ERR",message=e.ToString()}); }
        finally { dispatcher.InvokeShutdown(); }
    }

    private static async void Start(Type type)
    {
        try
        {
            extension=Activator.CreateInstance(type) switch {
                Extension instance => instance,
                object legacy => new LegacyEntry(legacy),
                _ => throw new InvalidOperationException("无法创建工程实例")
            };
            await extension.OnStartAsync();
            if (stopping==0) Send(new {op="started"});
        }
        catch (Exception e)
        {
            if (stopping!=0) return;
            Send(new {op="log",level="ERR",message=e.ToString()});
            Environment.ExitCode=1;
            dispatcher.InvokeShutdown();
        }
    }

    private sealed class LegacyEntry(object target) : Extension
    {
        public override void OnStart() => target.GetType().GetMethod("OnStart",Type.EmptyTypes)!.Invoke(target,null);
        public override void OnStop() => target.GetType().GetMethod("OnStop",Type.EmptyTypes)?.Invoke(target,null);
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
            if (args.Contains("--build")) return Deployment.Build(input).GetAwaiter().GetResult();
            Session.Send=Send;
            Session.Request=Request;
            Project.Name=input.Text("id");
            Project.Directory=input.Text("directory");
            DeviceCatalog.Load(input.GetProperty("devices"));
            Session.Running=input.GetProperty("running").Deserialize<string[]>()!;
            dispatcher=Dispatcher.CurrentDispatcher;
            _=Task.Run(Receive);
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
