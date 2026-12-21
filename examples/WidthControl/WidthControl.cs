using Workbench.SDK;

namespace Workshop;

/// <summary>整线参数按钮负责下发目标宽度。Hook 负责整线就绪检查和各站到位复位。</summary>
public sealed class WidthControl : Extension
{
    // 每站绑定四个设备变量。类型差异在这里处理，整线流程只遍历工站。
    private sealed record Axis(Device Device, Variable Ready, Variable Target,
        Variable Current, Variable Start, decimal ReadyCode = 1)
    {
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
            if (point is Variable<short> or Variable<ushort> or Variable<int> or Variable<uint>
                or Variable<long> or Variable<ulong> or Variable<decimal> or Variable<float> or Variable<double>) return;
            string expected = allowBool ? "Bool 或数值" : "数值";
            throw new InvalidOperationException($"{Device.Name}的「{point.Name}」须为{expected}类型，当前为 {point.DataType}");
        }

        // Bool 点看真假。数值点按本站约定的状态码判断，其他非零状态也不能放行。
        public async Task<bool> IsReadyAsync()
        {
            var value = await Ready.ReadAsync();
            return value is bool bit ? bit : Convert.ToDecimal(value) == ReadyCode;
        }

        // 开始调宽与就绪码无关。Bool 写开关量，数值点固定写 1 或 0。
        private Task SetStartAsync(bool active) => Start is Variable<bool> bit
            ? bit.WriteAsync(active)
            : Start.WriteAsync(active ? 1 : 0);

        public async Task AdjustAsync(CancellationToken token)
        {
            // 从本站目标变量读回本次目标，当前宽度按同一工程单位比较。
            decimal target = Convert.ToDecimal(await Target.ReadAsync());
            await SetStartAsync(true);
            while (Convert.ToDecimal(await Current.ReadAsync()) != target)
                await Task.Delay(100, token);
            await SetStartAsync(false);
            Log.Info($"{Device.Name} 到位 {target} mm，开始调宽已复位。");
        }
    }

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

        // 模拟器只监听本机回环。先占用三个端口，再让工作台连接。
        for (int i = 0; i < axes.Length; i++)
            simulators.Add(new LoopbackPlc(axes[i].Device, i,
                readyBit: axes[i].Ready is Variable<bool>, startBit: axes[i].Start is Variable<bool>));
        await Task.WhenAll(simulators.Select(plc => plc.StartAsync(Stopping)));
        Log.Info($"{axes.Length} 台模拟设备已连接，请在 MES 监控下发宽度。");
    }

    private async Task CheckReadyAsync(HookContext e)
    {
        if (e.Targets.Length != axes.Length || axes.Any(a => !e.Targets.Any(t => t.VariableId == a.Target.Id)))
        {
            e.Cancel("请检查各工站的目标宽度绑定");
            return;
        }
        // 每次下发前主动读全部就绪点，任一读取失败也不会进入默认写入。
        var checks = new Task<bool>[axes.Length];
        for (int i = 0; i < axes.Length; i++)
            checks[i] = axes[i].IsReadyAsync();

        bool[] ready = await Task.WhenAll(checks);
        var missing = new List<string>();
        for (int i = 0; i < axes.Length; i++)
            if (!ready[i]) missing.Add(axes[i].Device.Name);
        if (missing.Count > 0) e.Cancel(string.Join("、", missing) + "未就绪，整线取消下发");
    }

    private async Task StartWidthAsync(HookContext e)
    {
        if (!e.Success || e.Result!.Replaced) return;
        // 各站并行调宽，先到位的工站先复位。
        var adjustments = new Task[axes.Length];
        for (int i = 0; i < axes.Length; i++)
            adjustments[i] = axes[i].AdjustAsync(e.Cancellation);
        await Task.WhenAll(adjustments);
        Log.Info("整线调宽完成，所有开始调宽标志已复位。");
    }

    /// <summary>工程正常停止时关闭模拟设备，释放回环端口。</summary>
    public override void OnShutdown()
    {
        foreach (var plc in simulators) plc.Dispose();
    }
}
