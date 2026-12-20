using System.Text.Json;
using System.Threading.Channels;

namespace Workbench.SDK;

/// <summary>跨工程的强类型事件。输入 Topics. 选择在 Qt「事件定义」中配置的事件。</summary>
/// <typeparam name="T">发布值和订阅回调共用的数据类型。</typeparam>
public sealed class Topic<T>
{
    /// <summary>各工程用来传递消息的事件名称。</summary>
    public string Name { get; }

    /// <summary>按名称声明事件。推荐直接使用自动生成的 Topics 成员。</summary>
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

/// <summary>按运行时名称发布和订阅事件。固定事件可直接使用强类型 Topics。</summary>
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
        return Register(topic, typeof(T), value => handler(value.Deserialize<T>()!));
    }

    /// <summary>异步订阅指定名称的事件。每个订阅按顺序处理，异常不影响后续消息。</summary>
    public static IDisposable Subscribe<T>(string topic, Func<T, Task> handler) => Subscribe(topic, handler, 64);

    /// <summary>异步订阅并指定队列容量。队列满时拒绝新消息并记录错误。</summary>
    public static IDisposable Subscribe<T>(string topic, Func<T, Task> handler, int capacity)
    {
        ArgumentNullException.ThrowIfNull(handler);
        var queue = Channel.CreateBounded<JsonElement>(new BoundedChannelOptions(capacity) { SingleReader = true });
        return Register(topic, typeof(T), value => {
            if (!queue.Writer.TryWrite(value)) Log.Error($"事件「{topic}」队列已满（{capacity} 条），本条未处理");
        }, queue, value => handler(value.Deserialize<T>()!));
    }

    private static Listener Register(string name, Type type, Action<JsonElement> deliver,
        Channel<JsonElement>? queue = null, Func<JsonElement, Task>? handler = null)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(name);
        lock (Gate)
        {
            Session.Stop.Token.ThrowIfCancellationRequested();
            if (!Listeners.TryGetValue(name, out var list)) Listeners.Add(name, list = []);
            var listener = new Listener(name, type, deliver, queue);
            list.Add(listener);
            if (queue != null) listener.Start(queue.Reader, handler!);
            return listener;
        }
    }

    private sealed class Listener(string name, Type type, Action<JsonElement> deliver,
        Channel<JsonElement>? queue) : IDisposable
    {
        private volatile bool disposed;
        internal Task Completion { get; private set; } = Task.CompletedTask;

        internal void Receive(string valueType, JsonElement value)
        {
            if (disposed || Session.Stop.IsCancellationRequested) return;
            if (valueType != type.FullName)
            {
                Log.Error($"事件「{name}」类型不匹配，发布 {valueType}，订阅 {type.FullName}");
                return;
            }
            try { deliver(value); }
            catch (Exception error) { Log.Error($"事件「{name}」处理失败 · {error.Message}"); }
        }

        internal void Start(ChannelReader<JsonElement> reader, Func<JsonElement, Task> handler) =>
            Completion = RunAsync(reader, handler);

        private async Task RunAsync(ChannelReader<JsonElement> reader, Func<JsonElement, Task> handler)
        {
            var stopping = Session.Stop.Token;
            try
            {
                await foreach (var value in reader.ReadAllAsync(stopping))
                {
                    if (disposed || stopping.IsCancellationRequested) break;
                    try { await handler(value); }
                    catch (OperationCanceledException) when (stopping.IsCancellationRequested) { break; }
                    catch (Exception error) { Log.Error($"事件「{name}」处理失败 · {error.Message}"); }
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

    internal static void Receive(string topic, string valueType, JsonElement value)
    {
        Listener[] listeners;
        lock (Gate) listeners = Listeners.TryGetValue(topic, out var list) ? list.ToArray() : [];
        foreach (var listener in listeners) listener.Receive(valueType, value);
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
