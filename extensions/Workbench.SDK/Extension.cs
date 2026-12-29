using System.Diagnostics;
using System.Text.Json;

namespace Workbench.SDK;

/// <summary>扩展工程入口基类。工作台在初始化完成后保持工程运行并分发事件，正常停止时调用清理方法。</summary>
public abstract class Extension
{
    /// <summary>工程停止时取消的令牌，可用于结束异步循环和等待。</summary>
    public CancellationToken Stopping => Session.Stop.Token;
    /// <summary>每次启动时初始化一次。可在此订阅事件，方法返回后工程继续运行。需要异步初始化时请重写 OnInitializeAsync。</summary>
    public virtual void OnInitialize() { }
    /// <summary>工作台每次启动时调用一次，等待初始化完成后将工程标记为运行中。默认调用 OnInitialize，重写时通常只选一种。</summary>
    public virtual Task OnInitializeAsync() { OnInitialize(); return Task.CompletedTask; }

    /// <summary>工程正常停止时释放资源。此时 Stopping 已取消，无法再发起设备请求。需要异步清理时请重写 OnShutdownAsync。</summary>
    public virtual void OnShutdown() { }
    /// <summary>正常停止时执行异步清理，工作台等待清理完成。默认调用 OnShutdown，请在停止超时前返回。</summary>
    public virtual Task OnShutdownAsync() { OnShutdown(); return Task.CompletedTask; }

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
    /// <summary>保护跨回调的现场任务，在释放前禁止更改绑定和正常退出。任务结束时必须释放。</summary>
    public static IDisposable HoldConfiguration(string description, string lineId="", string parameterId="")
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(description);
        var id=Guid.NewGuid().ToString("N");
        Session.Send(new {op="holdConfiguration",id,description,lineId,parameterId});
        return new Hold(id);
    }
    private sealed class Hold(string id) : IDisposable
    {
        private int disposed;
        public void Dispose()
        {
            if (Interlocked.Exchange(ref disposed,1)==0)
                Session.Send(new {op="releaseConfiguration",id});
        }
    }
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
    internal static Func<string,string?> OpenCache = _ => throw new InvalidOperationException("未连接工作台");
    internal static bool AllReadings, AllFrames;

    // Time just the user code up to its first asynchronous suspension.
    internal readonly struct Timing(string name) : IDisposable
    {
        private readonly long start=Stopwatch.GetTimestamp();
        public void Dispose()
        {
            var elapsed=Stopwatch.GetElapsedTime(start).TotalMilliseconds;
            if (elapsed>200) Log.Warn($"慢回调 · {name} 同步执行 {elapsed:F0} ms，请使用异步处理");
        }
    }
    internal static void Callback(Action action, string? name=null)
    {
        try
        {
            if (name==null) { action(); return; }
            using var timer=new Timing(name);
            action();
        }
        catch (Exception e) { Log.Error(e.ToString()); }
    }
}
