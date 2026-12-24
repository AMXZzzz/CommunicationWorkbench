using Workbench.SDK;

namespace Workshop;

/// <summary>整线调宽入口。下发前检查所有工站，下发成功后各站并行调宽。</summary>
public sealed class WidthControl : Extension
{
    // 每站依次绑定设备、就绪、目标宽度、当前宽度、开始调宽。接驳台的就绪码为 2。
    private readonly Axis[] axes =
    [
        new(Devices.上板机, Devices.上板机.就绪, Devices.上板机.目标宽度, Devices.上板机.当前宽度, Devices.上板机.开始调宽),
        new(Devices.接驳台, Devices.接驳台.就绪, Devices.接驳台.目标宽度, Devices.接驳台.当前宽度, Devices.接驳台.开始调宽, ReadyCode: 2),
        new(Devices.下板机, Devices.下板机.就绪, Devices.下板机.目标宽度, Devices.下板机.当前宽度, Devices.下板机.开始调宽)
    ];

    private readonly List<LoopbackPlc> simulators = [];

    /// <summary>每次启动时检查点位并注册调宽操作。初始化完成后工程继续运行，等待整线下发。</summary>
    public override async Task OnInitializeAsync()
    {
        for (int i = 0; i < axes.Length; i++)
            axes[i].CheckTypes();

        var width = Lines.整线调宽测试线.Parameters.宽度;
        Hooks.Before(Hooks.ParameterWrite, CheckReadyAsync, lineId: width.LineId, targetId: width.Id);
        Hooks.After(Hooks.ParameterWrite, StartWidthAsync, lineId: width.LineId, targetId: width.Id);

        await StartSimulatorsAsync();
    }

    /// <summary>下发前并行读取所有就绪点。任一站未就绪时，整线不写入目标宽度。</summary>
    private async Task CheckReadyAsync(HookContext e)
    {
        var targets = e.Targets.Select(t => t.VariableId).ToHashSet();
        if (e.Targets.Length != axes.Length || axes.Any(axis => !targets.Contains(axis.Target.Id)))
        {
            e.Cancel("请检查各工站的目标宽度绑定");
            return;
        }

        bool[] ready = await Task.WhenAll(axes.Select(axis => axis.IsReadyAsync()));
        var missing = new List<string>();
        for (int i = 0; i < axes.Length; i++)
            if (!ready[i]) missing.Add(axes[i].Device.Name);

        if (missing.Count > 0)
            e.Cancel(string.Join("、", missing) + "未就绪，整线取消下发");
    }

    /// <summary>工作台写完全部目标后才开始调宽。各站先到位先复位。</summary>
    private async Task StartWidthAsync(HookContext e)
    {
        if (e.Result is not { Success: true, Replaced: false }) return;

        await Task.WhenAll(axes.Select(axis => axis.AdjustAsync(e.Cancellation)));
        Log.Info("整线调宽完成，所有开始调宽标志已复位。");
    }

    private async Task StartSimulatorsAsync()
    {
        // 先监听三个回环端口，再让工作台连接。
        for (int i = 0; i < axes.Length; i++)
        {
            var axis = axes[i];
            simulators.Add(new LoopbackPlc(axis.Device, i,
                readyBit: axis.Ready is Variable<bool>, startBit: axis.Start is Variable<bool>));
        }

        await Task.WhenAll(simulators.Select(plc => plc.StartAsync(Stopping)));
        Log.Info($"{axes.Length} 台模拟设备已连接，请在 MES 监控下发宽度。");
    }

    /// <summary>工程正常停止时关闭模拟设备，释放回环端口。</summary>
    public override void OnShutdown()
    {
        foreach (var plc in simulators) plc.Dispose();
    }
}
