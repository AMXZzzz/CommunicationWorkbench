using Workbench.SDK;

namespace Workshop;

/// <summary>整线参数按钮负责下发目标宽度。Hook 负责整线就绪检查和各站到位复位。</summary>
public sealed class WidthControl : Extension
{
    private sealed record Axis(Device Device, Variable Ready, Variable<decimal> Target,
        Variable<decimal> Current, Variable Start, decimal ReadyCode = 1)
    {
        // Bool 点看真假。数值点按本站约定的状态码判断，其他非零状态也不能放行。
        public async Task<bool> IsReadyAsync()
        {
            var value = await Ready.ReadAsync();
            if (value is bool bit) return bit;
            if (value is short or ushort or int or uint or long or ulong or decimal or float or double)
                return Convert.ToDecimal(value) == ReadyCode;
            throw new InvalidOperationException($"{Device.Name} 就绪点须为 Bool 或数值类型");
        }

        // 开始调宽与就绪码无关。Bool 写开关量，数值点固定写 1 或 0。
        public Task SetStartAsync(bool active) => Start is Variable<bool> bit
            ? bit.WriteAsync(active)
            : Start.WriteAsync(active ? 1 : 0);
    }

    private readonly Axis[] axes =
    [
        new(Devices.上板机, Devices.上板机.就绪, Devices.上板机.目标宽度, Devices.上板机.当前宽度, Devices.上板机.开始调宽),
        new(Devices.接驳台, Devices.接驳台.就绪, Devices.接驳台.目标宽度, Devices.接驳台.当前宽度, Devices.接驳台.开始调宽, ReadyCode: 2),
        new(Devices.下板机, Devices.下板机.就绪, Devices.下板机.目标宽度, Devices.下板机.当前宽度, Devices.下板机.开始调宽)
    ];
    private readonly List<LoopbackPlc> simulators = [];

    public override async Task OnStartAsync()
    {
        var width = Lines.整线调宽测试线.Parameters.宽度;
        Hooks.Before(Hooks.ParameterWrite, CheckReadyAsync, lineId: width.LineId, targetId: width.Id);
        Hooks.After(Hooks.ParameterWrite, StartWidthAsync, lineId: width.LineId, targetId: width.Id);

        // 模拟器只监听本机回环。先占用三个端口，再让工作台连接。
        for (int i = 0; i < axes.Length; i++)
            simulators.Add(new LoopbackPlc(axes[i].Device, i,
                readyBit: axes[i].Ready is Variable<bool>, startBit: axes[i].Start is Variable<bool>));
        await Task.WhenAll(simulators.Select(plc => plc.StartAsync(Stopping)));
        Log.Info("三台模拟设备已连接，请在 MES 监控下发宽度。");
    }

    private async Task CheckReadyAsync(HookContext e)
    {
        if (e.Targets.Length != axes.Length || axes.Any(a => !e.Targets.Any(t => t.VariableId == a.Target.Id)))
        {
            e.Cancel("请检查三个工站的目标宽度绑定");
            return;
        }
        // 每次下发前主动读全部就绪点，任一读取失败也不会进入默认写入。
        var ready = await Task.WhenAll(axes.Select(a => a.IsReadyAsync()));
        var missing = axes.Where((a, i) => !ready[i]).Select(a => a.Device.Name).ToArray();
        if (missing.Length > 0) e.Cancel(string.Join("、", missing) + "未就绪，整线取消下发");
    }

    private async Task StartWidthAsync(HookContext e)
    {
        if (!e.Success || e.Result!.Replaced) return;
        // 等待所有目标写入成功，再逐站保持启动信号，先到位的工站先复位。
        await Task.WhenAll(axes.Select(a => AdjustAsync(a, e.Cancellation)));
        Log.Info("整线调宽完成，所有开始调宽标志已复位。");
    }

    private static async Task AdjustAsync(Axis axis, CancellationToken token)
    {
        decimal target = await axis.Target.ReadAsync();
        await axis.SetStartAsync(true);
        while (await axis.Current.ReadAsync() != target)
            await Task.Delay(100, token);
        await axis.SetStartAsync(false);
        Log.Info($"{axis.Device.Name} 到位 {target:F1} mm，开始调宽已复位。");
    }

    public override void OnStop()
    {
        foreach (var plc in simulators) plc.Dispose();
    }
}
