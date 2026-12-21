using System.Threading.Channels;
using Workbench.SDK;

namespace Workshop;

/// <summary>每次扫码后写入测试 PLC，读回一致才提示成功。</summary>
public sealed class BarcodeToPlc : Extension
{
    private readonly RawChannel scanner = Devices.扫码枪.条码;
    private readonly Variable<string> target = Devices.测试PLC.条码;
    private readonly Channel<string> scans = Channel.CreateBounded<string>(64);
    private readonly DemoDevices demo = new();

    /// <summary>每次启动时初始化一次。返回后工程继续接收条码并按顺序写入测试 PLC。</summary>
    public override async Task OnInitializeAsync()
    {
        // 仅示例需要模拟设备。换用已连接的真实设备时，移除 demo 相关代码。
        await demo.StartAsync(Stopping);
        scanner.FrameReceived += OnBarcode;
        await scanner.StartAsync();
        _ = ForwardAsync();
        UI.Notify("扫码已就绪，请在「扩展操作」中点击「模拟扫码」");
    }

    private void OnBarcode(string barcode)
    {
        // Qt 已按 0D 0A 分帧。使用每帧事件，连续扫同一个码也会逐次写入。
        if (string.IsNullOrWhiteSpace(barcode)) return;
        if (barcode.Contains('\0'))
        {
            Log.Warn("条码包含字符串结束符，未下发");
            return;
        }
        if (!scans.Writer.TryWrite(barcode))
            Log.Error($"扫码队列已满，未下发 {barcode}");
    }

    private async Task ForwardAsync()
    {
        // 同一时刻只处理一个条码，避免下一次扫码覆盖本次回读。
        try
        {
            await foreach (var barcode in scans.Reader.ReadAllAsync(Stopping))
            {
                Stopping.ThrowIfCancellationRequested();
                try
                {
                    await target.WriteAsync(barcode);
                    string actual = await target.ReadAsync();
                    if (actual != barcode)
                    {
                        Log.Error($"条码回读不一致，发送「{barcode}」，读到「{actual}」");
                        UI.Notify("条码回读不一致，请核对 PLC");
                        continue;
                    }
                    string message = $"条码 {actual} 已写入测试 PLC {target.Address}，回读一致";
                    Log.Info(message);
                    UI.Notify(message);
                }
                catch (CommunicationException e)
                {
                    string step = e.Result.Operation == "write" ? "写入" : "回读";
                    Log.Error($"条码 {barcode} · {target.Address} {step}失败 · {e.Message}");
                    UI.Notify($"条码{step}失败，请查看运行中心");
                }
            }
        }
        catch (OperationCanceledException) when (Stopping.IsCancellationRequested) { }
    }

    /// <summary>正常停止时解除扫码回调、结束入队并释放模拟设备。</summary>
    public override void OnShutdown()
    {
        scanner.FrameReceived -= OnBarcode;
        scans.Writer.TryComplete();
        demo.Dispose();
    }
}
