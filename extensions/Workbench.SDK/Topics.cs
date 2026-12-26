using System.Diagnostics;
using System.Text.Json;
using System.Threading.Channels;

namespace Workbench.SDK;

/// <summary>跨工程的强类型事件。在各自工程中声明，收发双方约定相同的事件名和数据类型。</summary>
/// <typeparam name="T">发布值和订阅回调共用的数据类型。</typeparam>
public sealed class Topic<T>
{
    /// <summary>各工程用来传递消息的事件名称。</summary>
    public string Name { get; }

    /// <summary>按名称声明事件。例如在入口类中声明 private static readonly Topic&lt;string&gt; 扫码完成 = new("扫码完成");</summary>
    public Topic(string name)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(name);
        Name = name;
    }

    /// <summary>发布一条消息给当前订阅者。不会补发历史消息，也不等待订阅方完成。</summary>
    /// <param name="value">本次事件携带的数据。</param>
    public void Publish(T value) => Events.Publish(Name, value);

    /// <summary>订阅同步回调。工程停止时自动解除，返回值可用于提前取消。</summary>
    /// <param name="handler">收到事件时执行的同步方法。</param>
    public IDisposable Subscribe(Action<T> handler) => Events.Subscribe(Name, handler);

    /// <summary>按接收顺序逐条等待异步回调，异常记入日志后继续。工程停止时自动取消，默认最多排队 64 条。</summary>
    /// <param name="handler">返回 Task 的异步方法，例如写入 PLC 后回读核对。</param>
    public IDisposable Subscribe(Func<T, Task> handler) => Subscribe(handler, 64);

    /// <summary>指定异步订阅的队列容量。队列满时拒绝新消息并记录错误，保留已排队的消息。</summary>
    /// <param name="handler">逐条等待执行的异步方法。</param>
    /// <param name="capacity">此订阅可排队的消息数，必须大于零。</param>
    public IDisposable Subscribe(Func<T, Task> handler, int capacity) => Events.Subscribe(Name, handler, capacity);
}

/// <summary>按运行时名称发布和订阅事件。固定事件可用本工程的 Topic&lt;T&gt; 字段。</summary>
public static class Events
{
    private static readonly object Gate = new();
    private static readonly Dictionary<string, List<Listener>> Listeners = new();

    /// <summary>向当前订阅者广播一条消息，名称与数据类型应和接收端一致。</summary>
    public static void Publish<T>(string topic, T value)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(topic);
        Session.Stop.Token.ThrowIfCancellationRequested();
        Session.Send(new { op="event", topic, valueType=typeof(T).FullName, payload=JsonSerializer.Serialize(value) });
    }

    /// <summary>同步订阅指定名称的事件。工程停止时自动解除，也可提前调用 Dispose。</summary>
    public static IDisposable Subscribe<T>(string topic, Action<T> handler)
    {
        ArgumentNullException.ThrowIfNull(handler);
        return Register(topic, typeof(T), handler.Method.Name, value => handler(value.Deserialize<T>()!));
    }

    /// <summary>异步订阅指定名称的事件。每个订阅按顺序处理，异常不影响后续消息。</summary>
    public static IDisposable Subscribe<T>(string topic, Func<T, Task> handler) => Subscribe(topic, handler, 64);

    /// <summary>异步订阅并指定队列容量。队列满时拒绝新消息并记录错误。</summary>
    public static IDisposable Subscribe<T>(string topic, Func<T, Task> handler, int capacity)
    {
        ArgumentNullException.ThrowIfNull(handler);
        ArgumentOutOfRangeException.ThrowIfLessThan(capacity, 1);
        return Register(topic, typeof(T), handler.Method.Name, null, capacity, value => handler(value.Deserialize<T>()!));
    }

    private static Listener Register(string name, Type type, string method, Action<JsonElement>? deliver,
        int capacity = 0, Func<JsonElement, Task>? handler = null)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(name);
        lock (Gate)
        {
            Session.Stop.Token.ThrowIfCancellationRequested();
            if (!Listeners.TryGetValue(name, out var list)) Listeners.Add(name, list = []);
            var listener = new Listener(name, type, method, deliver, capacity);
            list.Add(listener);
            if (handler != null) listener.Start(handler);
            return listener;
        }
    }

    // One trace per publication. A slot identifies one callback in this project's snapshot.
    // Only the editor requests receipts. Neither the payload nor handler return values are re-sent.
    private readonly record struct Delivery(long Trace, int Slot, int Count, JsonElement Value)
    {
        internal void Report(string state, string method, string detail = "", long start = 0)
        {
            if (Trace == 0 || Session.Stop.IsCancellationRequested) return;
            Session.Send(new { op="eventReport", trace=Trace, slot=Slot, count=Count, state, method,
                detail=detail.Length>512 ? detail[..512]+"…" : detail,
                ms=start==0 ? 0 : Stopwatch.GetElapsedTime(start).TotalMilliseconds });
        }
    }

    private sealed class Listener(string name, Type type, string method, Action<JsonElement>? deliver,
        int capacity) : IDisposable
    {
        private readonly Channel<Delivery>? queue = capacity==0 ? null :
            Channel.CreateBounded<Delivery>(new BoundedChannelOptions(capacity) { SingleReader = true });
        private volatile bool disposed;
        internal Task Completion { get; private set; } = Task.CompletedTask;

        internal void Receive(string valueType, Delivery item)
        {
            if (disposed || Session.Stop.IsCancellationRequested) { item.Report("cancelled",method); return; }
            if (valueType != type.FullName)
            {
                item.Report("mismatch",method,$"发布 {valueType}，订阅 {type.FullName}");
                Log.Error($"事件「{name}」类型不匹配，发布 {valueType}，订阅 {type.FullName}");
                return;
            }
            if (queue != null)
            {
                if (queue.Writer.TryWrite(item)) item.Report("queued",method);
                else if (disposed) item.Report("cancelled",method);
                else
                {
                    item.Report("full",method,$"容量 {capacity} 条，本条未入队");
                    Log.Error($"事件「{name}」队列已满（{capacity} 条），本条未处理");
                }
                return;
            }
            item.Report("running",method);
            var start = Stopwatch.GetTimestamp();
            try { using var timer=new Session.Timing(method); deliver!(item.Value); }
            catch (Exception error) { Fail(item,error,start); return; }
            item.Report("returned",method,start:start);
        }

        private void Fail(Delivery item, Exception error, long start)
        {
            item.Report("failed",method,error.Message,start);
            Log.Error($"事件「{name}」处理失败 · {error.Message}");
        }

        internal void Start(Func<JsonElement, Task> handler) => Completion = RunAsync(handler);

        private async Task RunAsync(Func<JsonElement, Task> handler)
        {
            var stopping = Session.Stop.Token;
            try
            {
                await foreach (var item in queue!.Reader.ReadAllAsync(stopping).ConfigureAwait(false))
                {
                    if (stopping.IsCancellationRequested) break;
                    if (disposed) { item.Report("cancelled",method); continue; }
                    item.Report("running",method);
                    var start = Stopwatch.GetTimestamp();
                    try
                    {
                        Task work;
                        using (new Session.Timing(method)) work=handler(item.Value);
                        await work.ConfigureAwait(false);
                    }
                    catch (OperationCanceledException) when (stopping.IsCancellationRequested) { break; }
                    catch (Exception error) { Fail(item,error,start); continue; }
                    item.Report("returned",method,start:start);
                }
            }
            catch (OperationCanceledException) when (stopping.IsCancellationRequested) { }
        }

        public void Dispose()
        {
            lock (Gate)
            {
                if (disposed) return;
                disposed = true;
                var list = Listeners[name];
                list.Remove(this);
                if (list.Count == 0) Listeners.Remove(name);
                queue?.Writer.TryComplete();
            }
        }
    }

    internal static void Receive(string topic, string valueType, JsonElement value, long trace)
    {
        Listener[] listeners;
        lock (Gate) listeners = Listeners.TryGetValue(topic, out var list) ? list.ToArray() : [];
        if (listeners.Length==0) new Delivery(trace,0,0,value).Report("none","");
        for (var i=0;i<listeners.Length;++i)
            listeners[i].Receive(valueType,new Delivery(trace,i+1,listeners.Length,value));
    }

    internal static async Task StopAsync()
    {
        Listener[] listeners;
        lock (Gate) listeners = Listeners.Values.SelectMany(list => list).ToArray();
        foreach (var listener in listeners) listener.Dispose();
        // Give cancellable callbacks time to unwind within the host's stop deadline.
        try { await Task.WhenAll(listeners.Select(l => l.Completion)).WaitAsync(TimeSpan.FromMilliseconds(500)); }
        catch (TimeoutException) { Log.Warn("事件回调尚未结束，正在停止工程。"); }
    }
}
