using Workbench.SDK;

namespace Workshop;

/// <summary>一个工站的 YXD 字握手。所有通信均使用工作台变量，宽度直接用毫米。</summary>
internal sealed class Axis
{
    private readonly Device device;
    private readonly Variable<ushort> config, ready, alarm, done, confirm;
    private readonly Variable<int> status;
    private readonly Variable<decimal> current;
    public Variable<decimal> Target { get; }
    public string Name => device.Name;
    private readonly Action<string,ushort?> allow;
    private bool requested;

    public Axis(Device device, Action<string,ushort?> allow)
    {
        this.device = device;
        this.allow = allow;
        Variable<T> Point<T>(string slot)
        {
            var p = device.GetPoint<T>(WidthControl.Template, slot);
            Check(p.Access is "RO" or "RW" && !string.IsNullOrWhiteSpace(p.Address),
                p.Name + " 未绑定可读地址");
            return p;
        }

        config  = Point<ushort>("config");
        ready   = Point<ushort>("ready");
        alarm   = Point<ushort>("alarm");
        Target  = Point<decimal>("target");
        current = Point<decimal>("current");
        status  = Point<int>("status");
        confirm = Point<ushort>("confirm");
        done    = Point<ushort>("done");
        Check(Target.Decimals == 1 && current.Decimals == 1 && Target.DataType == "Int32" &&
              current.DataType == "Int32" && Target.Access == "RW" && confirm.Access == "RW",
              "请检查宽度类型、小数位和握手字权限");
        Variable[] points = [config, ready, alarm, Target, current, status, confirm, done];
        Check(points.Select(p => p.Address).Distinct(StringComparer.OrdinalIgnoreCase).Count() == points.Length,
              "调宽点位地址重复");
    }

    private void Check(bool allowed, string reason)
    {
        if (!allowed) throw new InvalidOperationException($"{Name} · {reason}");
    }

    /// <summary>确认总开关为开、没有报警、没有外部请求，并且允许申请调宽。</summary>
    public async Task CheckReadyAsync()
    {
        Check(device.IsConnected, "设备离线");
        Check((await config.ReadAsync() & 2) != 0, "MES 未启用");
        Check((await alarm.ReadAsync() & 1) == 0, "整机报警");
        Check(await confirm.ReadAsync() == 0 && await done.ReadAsync() == 0, "上次握手未复位");
        Check(await status.ReadAsync() != 2, "正在等待或执行调宽");
        ushort bits = await ready.ReadAsync();
        Check((bits & 0x0200) == 0, "外部位触发仍有效");
        Check((bits & 0x0100) != 0, "宽度不可调节");
    }

    /// <summary>各站写入后分别核对实际目标与 PLC 许可。同宽且无需动作时不触发。</summary>
    public async Task<bool> CheckTargetAsync(decimal width)
    {
        await CheckReadyAsync();
        Check(await Target.ReadAsync() == width, "目标回读不一致");
        decimal actual = await current.ReadAsync();
        int state = await status.ReadAsync();
        Check(state != 4, "PLC 拒收目标宽度");
        if (state == 0 && actual == width)
        {
            Log.Info($"{Name} 已在 {width:0.0} mm，无需调宽");
            return false;
        }
        Check(state == 1, $"调宽状态 {state}，尚未取得调宽许可，请核对现场允许调宽按钮");
        return true;
    }

    private async Task ConfirmAsync(ushort value)
    {
        allow(confirm.Id, value);
        try { await confirm.WriteAsync(value); }
        finally { allow(confirm.Id, null); }
    }

    public async Task RequestAsync()
    {
        requested = true;
        await ConfirmAsync(1);
        Log.Info($"{Name} 已发出本轮调宽确认");
    }

    /// <summary>单站独立等待完成。异常时仅撤销本次申请，绝不改动其他控制位。</summary>
    public async Task FinishAsync(decimal width, bool accepted, CancellationToken token)
    {
        if (!requested) return;
        try
        {
            if (!accepted) return;
            while (true)
            {
                await Task.Delay(250, token);
                Check(await Target.ReadAsync() == width, "目标已被更改");
                Check((await alarm.ReadAsync() & 1) == 0, "调宽期间发生报警");
                Check((await config.ReadAsync() & 2) != 0, "MES 已关闭");
                Check(await confirm.ReadAsync() == 1, "确认字被外部撤销");
                int state = await status.ReadAsync();
                Check(state != 4, "PLC 拒收目标宽度");
                if (state != 3 || await done.ReadAsync() != 1) continue;
                decimal actual = await current.ReadAsync();
                Check(actual == width, $"PLC 已完成，但当前宽度 {actual:0.0} mm 与目标 {width:0.0} mm 不一致");
                Log.Info($"{Name} 调宽完成，当前 {actual:0.0} mm，状态 3，完成字 1");
                return;
            }
        }
        finally
        {
            try
            {
                await ConfirmAsync(0);
                Check(await confirm.ReadAsync() == 0, "确认字复位回读异常");
                Log.Info($"{Name} 确认字已回读为 0");
            }
            catch (Exception ex)
            {
                Log.Error($"{Name} 确认字复位未确认，请现场检查 {confirm.Address}。{ex.Message}");
                throw;
            }
            finally { requested = false; }
        }
    }
}
