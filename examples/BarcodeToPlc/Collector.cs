using Workbench.SDK;

namespace Workshop;

/// <summary>接收扫码枪的每一帧条码，发布给追溯工程。</summary>
public sealed class Collector : Extension
{
    /// <summary>发布一帧完整条码，重复扫码也会逐次发布。</summary>
    private static readonly Topic<string> 扫码完成 = new("扫码完成");

#if BARCODE_DEMO
    private readonly DemoDevices demo = new();

    /// <summary>独立模拟工程退出时关闭本机模拟设备。</summary>
    public override void OnShutdown() => demo.Dispose();
#endif

    /// <summary>每次启动时初始化一次。先订阅扫码枪，再打开接收通道。返回后工程继续接收条码。</summary>
    public override async Task OnInitializeAsync()
    {
#if BARCODE_DEMO
        await demo.StartAsync(Stopping);
        var scanner = Devices.扫码枪.条码;
#else
        var device = Devices.GetAll().SingleOrDefault(d => d.Name == "扫码枪");
        var scanner = device?.Variables.SingleOrDefault(p => p.Name == "条码") as RawChannel;
        if (scanner == null)
        {
            Log.Warn("请在扫码枪下配置自由协议变量「条码」，连接设备后重启数据采集。");
            return;
        }
#endif
        scanner.FrameReceived += OnScan;
        await scanner.StartAsync();
        Log.Info($"扫码枪已就绪，每帧发布一次「{扫码完成.Name}」。");
    }

    /// <summary>Qt 已按 0D 0A 分帧，相同的条码连续扫两次也会发布两次。</summary>
    private void OnScan(string barcode)
    {
        if (string.IsNullOrWhiteSpace(barcode)) return;
        扫码完成.Publish(barcode);
        Log.Info($"已发布「{扫码完成.Name}」 {barcode}");
    }
}
