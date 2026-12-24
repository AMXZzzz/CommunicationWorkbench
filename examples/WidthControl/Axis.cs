using Workbench.SDK;

namespace Workshop;

/// <summary>一台设备的调宽轴。负责点位检查、就绪判断和到位复位。</summary>
/// <param name="Device">本工站绑定的设备。</param>
/// <param name="Ready">就绪信号。Bool 读取真假，数值与 ReadyCode 比较。</param>
/// <param name="Target">工作台下发后，从 PLC 读回的目标宽度。</param>
/// <param name="Current">PLC 反馈的当前宽度，与目标宽度使用相同单位。</param>
/// <param name="Start">开始调宽信号。调宽期间保持 1，到位后写 0。</param>
/// <param name="ReadyCode">数值型就绪信号的就绪码，默认 1。</param>
internal sealed record Axis(
    Device Device,
    Variable Ready,
    Variable Target,
    Variable Current,
    Variable Start,
    decimal ReadyCode = 1)
{
    /// <summary>初始化时检查本站四个点位。只有就绪和开始调宽可以使用 Bool。</summary>
    public void CheckTypes()
    {
        CheckPoint(Ready, allowBool: true);
        CheckPoint(Target);
        CheckPoint(Current);
        CheckPoint(Start, allowBool: true);
    }

    private void CheckPoint(Variable point, bool allowBool = false)
    {
        if (allowBool && point is Variable<bool>) return;
        if (point is Variable<short> or Variable<ushort>
            or Variable<int> or Variable<uint>
            or Variable<long> or Variable<ulong>
            or Variable<float> or Variable<double> or Variable<decimal>) return;

        string expected = allowBool ? "Bool 或数值" : "数值";
        throw new InvalidOperationException(
            $"{Device.Name}的「{point.Name}」须为{expected}类型，当前为 {point.DataType}");
    }

    /// <summary>每次下发前主动读就绪点。数值型只认本站配置的就绪码。</summary>
    public async Task<bool> IsReadyAsync()
    {
        var value = await Ready.ReadAsync();
        return value is bool bit ? bit : Convert.ToDecimal(value) == ReadyCode;
    }

    /// <summary>读回本次目标，启动本站调宽，每 100 毫秒检查一次，到位后独立复位。</summary>
    public async Task AdjustAsync(CancellationToken token)
    {
        decimal target = Convert.ToDecimal(await Target.ReadAsync());
        await SetStartAsync(true);

        while (Convert.ToDecimal(await Current.ReadAsync()) != target)
            await Task.Delay(100, token);

        await SetStartAsync(false);
        Log.Info($"{Device.Name} 到位 {target} mm，开始调宽已复位。");
    }

    // 开始信号只写开关量或 1/0，与就绪码无关。
    private Task SetStartAsync(bool active) => Start is Variable<bool> bit
        ? bit.WriteAsync(active)
        : Start.WriteAsync(active ? 1 : 0);
}
