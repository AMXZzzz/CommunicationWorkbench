using System.Text.Json;

namespace Workbench.SDK;

/// <summary>扩展工程入口基类。重写启动和停止方法实现工程逻辑。</summary>
public abstract class Extension
{
    /// <summary>工程停止时取消的令牌，可用于结束异步循环和等待。</summary>
    public CancellationToken Stopping => Session.Stop.Token;
    /// <summary>工程启动时执行的同步初始化逻辑。</summary>
    public virtual void OnStart() { }
    /// <summary>工程停止时执行的同步清理逻辑。</summary>
    public virtual void OnStop() { }
    /// <summary>工程启动时执行的异步初始化逻辑。默认调用 OnStart。</summary>
    public virtual Task OnStartAsync() { OnStart(); return Task.CompletedTask; }
    /// <summary>工程停止时执行的异步清理逻辑。默认调用 OnStop。</summary>
    public virtual Task OnStopAsync() { OnStop(); return Task.CompletedTask; }

    /// <summary>设备从离线变为在线时触发。启动时已在线的设备请查询 IsConnected。</summary>
    public virtual void OnDeviceConnected(Device device) { }
    /// <summary>设备从在线变为离线时触发，包括连接中断和主动断开。</summary>
    public virtual void OnDeviceDisconnected(Device device) { }
    /// <summary>普通变量每次成功采集时触发，包含轮询和主动读取。相同值也会触发。</summary>
    public virtual void OnSample(Sample point) { }
    /// <summary>普通变量或自由协议缓存收到不同的有效值时触发。相同值不重复触发。</summary>
    public virtual void OnValueChanged(Sample point) { }
    /// <summary>每帧自由协议报文触发一次，含通道、文本、原始十六进制和时间。</summary>
    public virtual void OnFrameReceived(RawFrame frame) { }
    /// <summary>本工程普通变量写入结束时触发，包括拒绝和失败。成功仅表示写入回执成功。</summary>
    public virtual void OnWriteCompleted(CommunicationResult result) { }
    /// <summary>本工程 SDK 请求收到回执时触发，包括读写、连接、设备添加和自由协议收发。</summary>
    public virtual void OnCommunicationCompleted(CommunicationResult result) { }
    /// <summary>请求失败、轮询失败、连接异常或通道异常关闭时触发。请求异常仍需由调用方捕获。</summary>
    public virtual void OnError(Error error) { }
    /// <summary>工作台新增报警时触发。已有报警可通过 Alarms.GetActiveAsync 查询。</summary>
    public virtual void OnAlarm(Alarm alarm) { }
    /// <summary>报警条件恢复、来源失效或扩展撤销报警时触发，Reason 为结束原因。</summary>
    public virtual void OnAlarmCleared(Alarm alarm) { }
}

/// <summary>当前扩展工程的信息。</summary>
public static class Project
{
    /// <summary>当前扩展工程名称。</summary>
    public static string Name { get; internal set; } = "";
    /// <summary>当前扩展工程的目录路径。</summary>
    public static string Directory { get; internal set; } = "";
}

/// <summary>将消息写入工作台工程日志。</summary>
public static class Log
{
    /// <summary>记录普通运行信息。</summary>
    public static void Info(string message) => Write("INF", message);
    /// <summary>记录警告信息。</summary>
    public static void Warn(string message) => Write("WRN", message);
    /// <summary>记录错误信息。</summary>
    public static void Error(string message) => Write("ERR", message);
    private static void Write(string level, string message) => Session.Send(new { op="log", level, message, business=true });
}

/// <summary>在扩展工程之间发布和订阅消息。</summary>
public static class Events
{
    private static readonly object Gate = new();
    private static readonly Dictionary<string,List<Action<JsonElement>>> Listeners = new();
    /// <summary>向指定主题发布消息。消息类型应与订阅端一致。</summary>
    public static void Publish<T>(string topic, T value) =>
        Session.Send(new { op="event", topic, payload=JsonSerializer.Serialize(value) });
    /// <summary>订阅指定主题。调用返回对象的 Dispose 方法取消订阅。</summary>
    public static IDisposable Subscribe<T>(string topic, Action<T> handler)
    {
        void Deliver(JsonElement data) => handler(data.Deserialize<T>()!);
        lock (Gate)
        {
            if (!Listeners.TryGetValue(topic, out var list)) Listeners.Add(topic, list = []);
            list.Add(Deliver);
        }
        return new Registration(() => { lock (Gate) Listeners[topic].Remove(Deliver); });
    }
    internal static void Receive(string topic, JsonElement value)
    {
        Action<JsonElement>[] actions;
        lock (Gate) actions = Listeners.TryGetValue(topic, out var list) ? list.ToArray() : [];
        foreach (var action in actions) Session.Callback(() => action(value));
    }
}

/// <summary>按名称查询扩展工程的运行状态。</summary>
public sealed record ExtensionInfo(string Name)
{
    /// <summary>该扩展工程当前是否正在运行。</summary>
    public bool IsRunning => Session.Running.Contains(Name);
}

// Each host process owns one SDK session. Only the host has access to the transport.
internal static class Session
{
    internal static Action<object> Send = _ => throw new InvalidOperationException("未连接工作台");
    internal static Func<object,Task<CommunicationResult>> Request = _ => throw new InvalidOperationException("未连接工作台");
    internal static Func<object,CancellationToken,Task<string>> Invoke = (_,_)=>throw new InvalidOperationException("未连接工作台");
    internal static readonly CancellationTokenSource Stop = new();
    internal static volatile string[] Running = [];
    internal static void Callback(Action action)
    {
        try { action(); }
        catch (Exception e) { Log.Error(e.ToString()); }
    }
}
