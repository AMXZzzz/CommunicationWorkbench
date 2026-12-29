using System.Globalization;

namespace Workbench.SDK;

/// <summary>单个下发目标的写入结果。StationId 为空时代表线主控，Error 为空时表示成功。</summary>
public sealed record LineReceipt(string StationId,string Name,string DeviceId,string VariableId,string Value,string Error)
{
    /// <summary>该目标已收到成功回执。</summary>
    public bool Success => string.IsNullOrEmpty(Error);
}

/// <summary>首次下发回执。Total 为目标数，Success 为成功数，Items 按目标顺序排列，Details 按完成顺序提供中文摘要。</summary>
public sealed record LineResult(int Total,int Success,LineReceipt[] Items,string[] Details)
{
    /// <summary>写入确认后，扩展继续核对或发起握手时的异常。未改变实际写入计数。</summary>
    public string PostError { get; init; } = "";
    /// <summary>全部目标已确认且后续扩展处理未报告异常。实际到位状态请另查现场读数。</summary>
    public bool Succeeded => Total>0 && Total==Success && string.IsNullOrEmpty(PostError);
}

/// <summary>现场状态快照。State 为 run、stop、alarm、offline 或 unknown。Holding 为当前保持的指令列表。</summary>
public sealed record LineSnapshot(string State,string[] Holding,Alarm[] Alarms);

/// <summary>整线或单个工站。所有操作由工作台按现场配置执行。</summary>
public abstract class LineTarget
{
    /// <summary>所属产线标识。</summary>
    public string LineId { get; }
    /// <summary>工站标识。操作整线时为空。</summary>
    public string StationId { get; }
    /// <summary>产线或工站的标识。</summary>
    public string Id => StationId.Length==0 ? LineId : StationId;
    /// <summary>现场显示名称。</summary>
    public string Name { get; }
    /// <summary>主控或工站绑定的设备标识。</summary>
    public string DeviceId { get; }
    private protected LineTarget(string lineId,string stationId,string name,string deviceId) =>
        (LineId,StationId,Name,DeviceId)=(lineId,stationId,name,deviceId);

    /// <summary>查询现场当前状态、保持指令和活动报警。</summary>
    public Task<LineSnapshot> GetSnapshotAsync() =>
        Workspace.Query<LineSnapshot>(new {op="snapshot",lineId=LineId,stationId=StationId});
    private Task<LineResult> Execute(string command) =>
        Workspace.Query<LineResult>(new {op="execute",lineId=LineId,stationId=StationId,command});
    /// <summary>请求启动，等待工作台现场确认及首次下发回执。</summary>
    public Task<LineResult> StartAsync() => Execute("start");
    /// <summary>请求停止，等待首次下发回执。</summary>
    public Task<LineResult> StopAsync() => Execute("stop");
    /// <summary>请求复位，须先确认相关报警并在工作台确认下发。</summary>
    public Task<LineResult> ResetAsync() => Execute("reset");
    /// <summary>撤销本范围内的保持补发，不改变已写入的值。</summary>
    public async Task CancelHoldAsync() =>
        await Session.Invoke(new {op="cancelHold",lineId=LineId,stationId=StationId},default).ConfigureAwait(false);
}

/// <summary>产线。可通过 Lines 目录或标识访问工站和整线参数。</summary>
public abstract class ProductionLine : LineTarget
{
    /// <summary>供工作台自动生成产线目录使用。</summary>
    protected ProductionLine(string id,string name,string deviceId) : base(id,"",name,deviceId) { }
    /// <summary>枚举本线的工站。</summary>
    public abstract IReadOnlyList<Station> GetStations();
    /// <summary>枚举本线的参数。</summary>
    public abstract IReadOnlyList<LineParameter> GetParameters();
}

/// <summary>单个工站，状态和控制指令限定在该工站。</summary>
public sealed class Station : LineTarget
{
    /// <summary>整线参数 ID 到工站变量 ID 的映射，不含未参与的工站参数。</summary>
    public IReadOnlyDictionary<string,string> ParameterBindings { get; internal init; } = new Dictionary<string,string>();
    /// <summary>按产线和工站标识创建访问入口。</summary>
    public Station(string lineId,string id,string name,string deviceId) : base(lineId,id,name,deviceId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(id);
    }
}

/// <summary>参数回读。Summary 为带单位的显示值，Mixed 表示读数不一致，Details 逐行列出来源。</summary>
public sealed record ParameterReadback(string Summary,bool Mixed,string Details);

/// <summary>整线参数，按当前配置分发到主控和各工站。</summary>
public sealed record LineParameter(string LineId,string Id,string Name,string Unit)
{
    /// <summary>线主控的参数变量 ID。未配置时为空。</summary>
    public string MasterVariableId { get; internal init; }="";
    /// <summary>查询当前缓存回读。无有效值时显示破折号。</summary>
    public Task<ParameterReadback> ReadAsync() =>
        Workspace.Query<ParameterReadback>(new {op="parameterRead",lineId=LineId,paramId=Id});
    /// <summary>下发参数并等待逐站回执。运行中改参数需要在工作台确认。</summary>
    public Task<LineResult> WriteAsync(object value) =>
        Workspace.Query<LineResult>(new {op="parameterWrite",lineId=LineId,paramId=Id,
            value=Convert.ToString(value,CultureInfo.InvariantCulture)});
}

/// <summary>单次报警记录。RaisedAt、AckedAt、EndedAt 是 Unix 毫秒时间，0 表示尚未发生。Extension 为来源工程标识。</summary>
public sealed record Alarm(string Key,string Name,string Code,string Severity,string Advice,string LineId,string LineName,
    string StationId,string StationName,long RaisedAt,long AckedAt,long EndedAt,string? Reason,string? Extension,bool Waiting)
{
    /// <summary>关联设备的标识，未绑定时为空。</summary>
    public string DeviceId { get; init; }="";
    /// <summary>现场报警点位的显示名称，业务报警显示来源工程。</summary>
    public string Variable { get; init; }="";
    /// <summary>现场报警点位地址。</summary>
    public string Address { get; init; }="";
    /// <summary>触发报警的条件。</summary>
    public string Condition { get; init; }="";
    /// <summary>报警记录的现场读数文本，业务报警没有读数。</summary>
    public string Value { get; init; }="";

    /// <summary>仅确认当前这一次报警，已恢复或重新触发时拒绝。</summary>
    public async Task AcknowledgeAsync() =>
        await Session.Invoke(new {op="ack",key=Key,raisedAt=RaisedAt},default).ConfigureAwait(false);
}

/// <summary>查询现场报警、发布和解除本工程的业务报警。</summary>
public static class Alarms
{
    /// <summary>查询当前活动报警，包含现场规则报警。</summary>
    public static Task<Alarm[]> GetActiveAsync() => Workspace.Query<Alarm[]>(new {op="alarms"});
    /// <summary>查询已结束的报警，按结束时间倒序返回。</summary>
    public static Task<Alarm[]> GetHistoryAsync() => Workspace.Query<Alarm[]>(new {op="history"});
    /// <summary>发布报警。相同工程、范围和名称重复触发只保留一次。severity 支持 alarm、warning、info。</summary>
    public static Task<Alarm> RaiseAsync(string name,LineTarget? scope=null,string code="",string advice="",string severity="alarm") =>
        Workspace.Query<Alarm>(new {op="raise",name,code,advice,severity,lineId=scope?.LineId??"",stationId=scope?.StationId??""});
    /// <summary>解除本工程指定范围和名称的报警，返回是否找到活动记录。</summary>
    public static Task<bool> ClearAsync(string name,LineTarget? scope=null) =>
        Workspace.Query<bool>(new {op="clear",name,lineId=scope?.LineId??"",stationId=scope?.StationId??""});
}
