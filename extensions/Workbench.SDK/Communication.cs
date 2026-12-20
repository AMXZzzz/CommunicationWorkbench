namespace Workbench.SDK;

/// <summary>一次成功的普通变量采集或自由协议缓存更新。Value 和 Timestamp 是本次快照。</summary>
public sealed record Sample(Variable Variable, object Value, DateTimeOffset Timestamp)
{
    /// <summary>采集点显示名。跨设备识别请使用 Variable.Id。</summary>
    public string Name => Variable.Name;
}

/// <summary>自由协议完整报文。Text 是解码文本，Hex 保留原始字节，包含帧头和帧尾。</summary>
public sealed record RawFrame(RawChannel Channel, string Text, string Hex, DateTimeOffset Timestamp);

/// <summary>通信错误。Code 为分类，Message 保留现场原因。后台通知的 Ticket 为 0。</summary>
public sealed record Error(string Code, string Message, string Operation, string DeviceId,
    string VariableId, string Address, DateTimeOffset Timestamp, int Ticket = 0);

/// <summary>当前工程的请求回执。Ticket 在宿主进程内唯一，ElapsedMs 是工作台处理耗时（毫秒）。</summary>
public sealed record CommunicationResult(int Ticket, string Operation, string DeviceId, string VariableId,
    string Address, string Value, DateTimeOffset Timestamp, long ElapsedMs, Error? Error)
{
    /// <summary>请求是否成功。连接请求受理后，请通过设备上线回调确认连接。</summary>
    public bool Success => Error is null;
}

/// <summary>工作台拒绝请求或通信失败。兼容原有 InvalidOperationException 捕获方式。</summary>
public sealed class CommunicationException : InvalidOperationException
{
    /// <summary>失败请求的完整回执，包含错误分类、点位、请求号和耗时。</summary>
    public CommunicationResult Result { get; }
    internal CommunicationException(CommunicationResult result) : base(result.Error!.Message) => Result=result;
}
