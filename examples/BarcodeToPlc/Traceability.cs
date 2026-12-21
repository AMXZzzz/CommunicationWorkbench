using Workbench.SDK;

namespace Workshop;

/// <summary>订阅采集工程的条码，写入测试 PLC 并回读核对。</summary>
public sealed class Traceability : Extension
{
    /// <summary>订阅扫码枪的完整条码，按接收顺序写入测试 PLC。</summary>
    private static readonly Topic<string> 扫码完成 = new("扫码完成");

    private Variable<string>? target;

    /// <summary>每次启动时订阅一次「扫码完成」。返回后工程继续运行，每次收到条码都会调用 OnBarcode。</summary>
    public override void OnInitialize()
    {
        扫码完成.Subscribe(OnBarcode);
        var plc = Devices.GetAll().SingleOrDefault(d => d.Name == "测试PLC");
        target = plc?.Variables.SingleOrDefault(p => p.Name == "条码") as Variable<string>;
        if (target == null || target.DataType != "String" || target.Access != "RW")
        {
            target = null;
            Log.Warn("仅记录条码。请在测试PLC下配置可读写的 String 变量「条码」，再重启扫码追溯。");
            return;
        }
        Log.Info($"已订阅「{扫码完成.Name}」，写入测试PLC.条码 {target.Address} 后回读核对。");
    }

    /// <summary>SDK 等上一条处理结束后再传入下一条，连续扫码时写入和回读不会交错。</summary>
    private async Task OnBarcode(string barcode)
    {
        Log.Info($"收到条码 {barcode}");
        if (target == null) return;
        if (string.IsNullOrWhiteSpace(barcode) || barcode.Contains('\0'))
        {
            Log.Warn("条码为空或包含字符串结束符，未下发。");
            return;
        }

        try
        {
            await target.WriteAsync(barcode);
            string actual = await target.ReadAsync();
            if (actual == barcode)
                Log.Info($"条码 {barcode} 已写入测试 PLC {target.Address}，回读一致");
            else
                Log.Error($"条码回读不一致，发送「{barcode}」，读到「{actual}」");
        }
        catch (CommunicationException error)
        {
            string step = error.Result.Operation == "write" ? "写入" : "回读";
            Log.Error($"条码 {barcode} {step}失败 · {error.Message}");
        }
    }
}
