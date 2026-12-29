
// Compiled into each independent project alongside Catalog, using Workbench.SDK.Services.
#nullable enable

/// <summary>一次操作的最终结果。替代执行可返回业务数据。Items 只包含真实的写入回执。</summary>
public sealed record HookResult(bool Success, string Error = "", string Data = "null",
    bool Cancelled = false, bool Replaced = false, LineReceipt[]? Items = null)
{
    /// <summary>按约定的类型读取自定义返回数据。</summary>
    public T? Read<T>() => System.Text.Json.JsonSerializer.Deserialize<T>(Data);
}

/// <summary>每次操作独立的上下文。请使用稳定 ID 筛选目标，同名产线和参数可能并存。</summary>
public sealed class HookContext
{
    /// <summary>本次操作的唯一编号，前后钩子使用同一编号。</summary>
    public string OperationId { get; init; } = "";
    /// <summary>操作名，如 Hooks.ParameterWrite 或自定义操作名。</summary>
    public string Action { get; init; } = "";
    /// <summary>触发来源，包含本机、浏览器或扩展标识。</summary>
    public string Source { get; init; } = "";
    /// <summary>发起直接写入的扩展 ID。手动操作无此标识。</summary>
    public string SourceProject { get; init; } = "";
    /// <summary>产线 ID。</summary>
    public string LineId { get; init; } = "";
    /// <summary>工站 ID，整线操作时为空。</summary>
    public string StationId { get; init; } = "";
    /// <summary>整线参数 ID。</summary>
    public string ParameterId { get; init; } = "";
    /// <summary>普通变量 ID。</summary>
    public string VariableId { get; init; } = "";
    /// <summary>设备 ID。</summary>
    public string DeviceId { get; init; } = "";
    /// <summary>当前参数、变量、工站或产线的显示名称。</summary>
    public string Name { get; init; } = "";
    /// <summary>参数名称，非参数操作时为空。</summary>
    public string ParameterName => ParameterId.Length == 0 ? "" : Name;
    /// <summary>用户最初输入的值。</summary>
    public string OriginalValue { get; init; } = "";
    /// <summary>可在 Before 或转交默认操作之前修改参数和普通变量的写入值，工作台将重新校验。</summary>
    public string Value { get; set; } = "";
    /// <summary>自定义操作的 JSON 数据。使用 Read 和 SetData 传递业务对象。</summary>
    public string Data { get; set; } = "null";
    /// <summary>计划下发目标，包含工站、设备、变量 ID 和写入值。</summary>
    public LineReceipt[] Targets { get; init; } = [];
    /// <summary>After 阶段的执行结果，含失败原因、取消状态、替代标记和逐站回执。</summary>
    public HookResult? Result { get; init; }
    /// <summary>After 阶段是否成功。写入成功不代表设备已到位。</summary>
    public bool Success => Result?.Success == true;
    /// <summary>调用超时、工程停止或调用被撤销时取消。</summary>
    [System.Text.Json.Serialization.JsonIgnore]
    public CancellationToken Cancellation { get; internal set; }
    internal string? Veto { get; private set; }
    /// <summary>取消本次下发并向发起端说明原因。适用于 Before。</summary>
    public void Cancel(string reason) => Veto = string.IsNullOrWhiteSpace(reason) ? "扩展取消操作" : reason;
    /// <summary>按业务类型读取自定义操作的参数。</summary>
    public T? Read<T>() => System.Text.Json.JsonSerializer.Deserialize<T>(Data);
    /// <summary>修改传递给后续自定义处理器的数据。</summary>
    public void SetData<T>(T value) => Data = System.Text.Json.JsonSerializer.Serialize(value);
    /// <summary>Replace 中转交给下一处理器或工作台原操作，最多调用一次，返回真实结果。</summary>
    public Task<HookResult> NextAsync() => Hooks.Call("next", new { OperationId, Value, Data }, Cancellation);
    /// <summary>替代操作已自行完成，可附带自定义返回数据。</summary>
    public HookResult Ok(object? data = null) => new(true, Data: System.Text.Json.JsonSerializer.Serialize(data));
    /// <summary>替代操作失败，不再执行默认操作。</summary>
    public HookResult Fail(string reason) => new(false, string.IsNullOrWhiteSpace(reason) ? "扩展执行失败" : reason);
}

/// <summary>操作钩子。优先级数字越小越先执行，注册返回的对象可用 Dispose 注销。</summary>
public static class Hooks
{
    /// <summary>整线参数下发。</summary>
    public const string ParameterWrite = "参数下发";
    /// <summary>整线启动。</summary>
    public const string LineStart = "整线启动";
    /// <summary>整线停止。</summary>
    public const string LineStop = "整线停止";
    /// <summary>整线复位。</summary>
    public const string LineReset = "整线复位";
    /// <summary>单工站启动。</summary>
    public const string StationStart = "工站启动";
    /// <summary>单工站停止。</summary>
    public const string StationStop = "工站停止";
    /// <summary>单工站复位。</summary>
    public const string StationReset = "工站复位";
    /// <summary>直接写入普通变量。产线内部拆分的写入和脉冲回零不重复触发。</summary>
    public const string VariableWrite = "变量写入";
    private static int serial;

    /// <summary>执行前检查。可取消或修改值。lineId 限定产线，targetId 限定参数、工站或变量 ID。</summary>
    public static IDisposable Before(string action, Func<HookContext, Task> handler,
        int priority = 0, string lineId = "", string targetId = "", string slotTemplate = "", string slotKey = "") =>
        Register("before", action, handler, null, priority, lineId, targetId, slotTemplate, slotKey);

    /// <summary>结束后接收一次结果，包括取消、部分失败和替代执行。异常会记入工作台日志。</summary>
    public static IDisposable After(string action, Func<HookContext, Task> handler,
        int priority = 0, string lineId = "", string targetId = "", string slotTemplate = "", string slotKey = "") =>
        Register("after", action, handler, null, priority, lineId, targetId, slotTemplate, slotKey);

    /// <summary>替代默认操作。返回 e.Ok 或 e.Fail，或 await e.NextAsync() 转交执行。</summary>
    public static IDisposable Replace(string action, Func<HookContext, Task<HookResult>> handler,
        int priority = 0, string lineId = "", string targetId = "", string slotTemplate = "", string slotKey = "") =>
        Register("replace", action, null, handler, priority, lineId, targetId, slotTemplate, slotKey);

    private static IDisposable Register(string phase, string action, Func<HookContext, Task>? observe,
        Func<HookContext, Task<HookResult>>? replace, int priority, string lineId, string targetId,
        string slotTemplate, string slotKey)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(action);
        if (slotTemplate.Length!=0 || slotKey.Length!=0)
        {
            ArgumentException.ThrowIfNullOrWhiteSpace(slotTemplate);
            ArgumentException.ThrowIfNullOrWhiteSpace(slotKey);
        }
        if (observe == null && replace == null) throw new ArgumentNullException("handler");
        string name = "@hook/" + System.Text.Json.JsonSerializer.Serialize(new {
            phase, action, priority, lineId, targetId, slotTemplate, slotKey, index = Interlocked.Increment(ref serial)
        });
        return Services.RegisterAsync<HookContext, object>(name, async (e, token) =>
        {
            e.Cancellation = token;
            if (replace != null) return await replace(e);
            await observe!(e);
            return new { e.Value, e.Data, e.Veto };
        });
    }

    internal static Task<HookResult> Call(string name, object request, CancellationToken token) =>
        Services.CallAsync<HookResult>("@workbench", name, request, TimeSpan.FromMinutes(2), token);

    /// <summary>发起自定义业务操作，运行跨工程 Before、Replace、业务主体和 After。保留的内置操作只能通过正常入口触发。</summary>
    public static async Task<HookResult> ExecuteAsync(string action, object? data = null,
        Func<HookContext, Task<HookResult>>? execute = null, CancellationToken cancellation = default)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(action);
        string body = execute == null ? "" : "@body/" + Guid.NewGuid().ToString("N");
        using var registration = execute == null ? null :
            Services.RegisterAsync<HookContext, HookResult>(body, (e, token) =>
            {
                e.Cancellation = token;
                return execute(e);
            });
        return await Call("execute", new { action, body, data = System.Text.Json.JsonSerializer.Serialize(data) }, cancellation);
    }
}
