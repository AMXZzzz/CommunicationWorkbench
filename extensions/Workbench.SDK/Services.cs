using System.Text.Json;

namespace Workbench.SDK;

/// <summary>工作台或其他工程拒绝请求，Code 为错误分类。</summary>
public sealed class WorkbenchException : Exception
{
    /// <summary>错误分类，例如 ServiceUnavailable、ServiceError、AccessDenied、Rejected。</summary>
    public string Code { get; }
    internal WorkbenchException(string code,string message) : base(message) => Code=code;
}

internal static class Workspace
{
    internal static readonly JsonSerializerOptions Json=new(JsonSerializerDefaults.Web);
    internal static async Task<T> Query<T>(object body,CancellationToken cancellation=default) =>
        JsonSerializer.Deserialize<T>(await Session.Invoke(body,cancellation).ConfigureAwait(false),Json)!;
}

/// <summary>已注册的服务，由工程名和服务名唯一确定。</summary>
public sealed record ServiceInfo(string Project, string Name);

/// <summary>工程间的请求和应答。数据以 JSON 传递，服务端与调用端约定相同的数据结构。</summary>
public static class Services
{
    private static readonly Dictionary<string,Func<string,CancellationToken,Task<string>>> Handlers=new();
    private static readonly Dictionary<int,CancellationTokenSource> Active=new();
    private static TaskCompletionSource? idle;

    /// <summary>列出当前运行工程提供的服务。</summary>
    public static Task<ServiceInfo[]> GetAllAsync() => Workspace.Query<ServiceInfo[]>(new {op="services"});

    /// <summary>注册同步服务。工程内名称必须唯一，Dispose 停止接收新调用。</summary>
    public static IDisposable Register<TRequest,TResponse>(string name,Func<TRequest,TResponse> handler)
    {
        ArgumentNullException.ThrowIfNull(handler);
        return RegisterAsync<TRequest,TResponse>(name,(data,_)=>Task.FromResult(handler(data)));
    }

    /// <summary>注册异步服务。调用者取消、超时、退出或本工程停止时，处理器令牌会被取消。</summary>
    public static IDisposable RegisterAsync<TRequest,TResponse>(string name,Func<TRequest,CancellationToken,Task<TResponse>> handler)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(name);
        ArgumentNullException.ThrowIfNull(handler);
        async Task<string> Invoke(string payload,CancellationToken token) =>
            JsonSerializer.Serialize(await handler(JsonSerializer.Deserialize<TRequest>(payload)!,token).ConfigureAwait(false));
        lock (Handlers)
        {
            Handlers.Add(name,Invoke);
            Session.Send(new { op="serviceRegister",name });
        }
        return new Registration(()=>{
            lock (Handlers)
            {
                Handlers.Remove(name);
                Session.Send(new { op="serviceRemove",name });
            }
        });
    }

    /// <summary>调用运行中的工程服务。默认 10 秒超时，超时抛出 TimeoutException，远端错误抛出 WorkbenchException。不会自动重试。</summary>
    public static async Task<TResponse> CallAsync<TResponse>(string project,string name,object? request,
        TimeSpan? timeout=null,CancellationToken cancellationToken=default)
    {
        using var deadline=new CancellationTokenSource(timeout??TimeSpan.FromSeconds(10));
        using var linked=CancellationTokenSource.CreateLinkedTokenSource(cancellationToken,deadline.Token);
        try
        {
            var body=new {op="call",project,name,payload=JsonSerializer.Serialize(request)};
            return JsonSerializer.Deserialize<TResponse>(await Session.Invoke(body,linked.Token).ConfigureAwait(false))!;
        }
        catch (OperationCanceledException e) when (deadline.IsCancellationRequested && !cancellationToken.IsCancellationRequested && !Session.Stop.IsCancellationRequested)
        {
            throw new TimeoutException($"调用 {project} / {name} 超时",e);
        }
    }

    internal static void Cancel(int route)
    {
        lock (Active) if (Active.TryGetValue(route,out var source)) _=source.CancelAsync();
    }

    internal static Task DrainAsync()
    {
        lock (Active) return Active.Count==0 ? Task.CompletedTask :
            (idle ??= new(TaskCreationOptions.RunContinuationsAsynchronously)).Task;
    }

    internal static async Task HandleAsync(JsonElement packet)
    {
        var route=packet.GetProperty("route").GetInt32();
        using var source=CancellationTokenSource.CreateLinkedTokenSource(Session.Stop.Token);
        // Register on the input thread so even an immediately following cancel
        // finds the request. Never call a handler or wait for its lock there.
        lock (Active) Active.Add(route,source);
        await Task.Yield();
        try
        {
            source.Token.ThrowIfCancellationRequested();
            Func<string,CancellationToken,Task<string>>? handler;
            lock (Handlers) handler=Handlers.GetValueOrDefault(packet.Text("name"));
            if (handler==null) throw new InvalidOperationException("服务已注销");
            Task<string> work;
            using (new Session.Timing("服务 "+packet.Text("name")))
                work=handler(packet.Text("payload"),source.Token);
            var value=await work.ConfigureAwait(false);
            Session.Send(new {op="serviceResult",route,value,error=""});
        }
        catch (Exception e)
        {
            var reason=e.GetBaseException();
            Session.Send(new {op="serviceResult",route,value="",error=reason.Message.Length>0?reason.Message:reason.GetType().Name});
        }
        finally
        {
            lock (Active)
            {
                Active.Remove(route);
                if (Active.Count==0) { idle?.TrySetResult(); idle=null; }
            }
        }
    }
}
