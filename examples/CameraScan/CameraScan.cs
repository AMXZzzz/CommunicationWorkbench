using System.IO;
using Workbench.SDK;

namespace Workshop;

/// <summary>一个 PLC 请求号对应一次扫码。收到设备确认号后，才结束本轮。</summary>
public sealed class CameraScan : Extension
{
    private const ushort Success = 1, NoRead = 2, CameraTimeout = 3;
    private readonly DemoDevices demo = new();
    private readonly RawChannel scanner = Devices.视界相机.扫码;
    private uint lastRequest;
    private int busy;
    private bool timedOut;

    public override async Task OnInitializeAsync()
    {
        await demo.StartAsync(Stopping);
        await scanner.StartAsync();
        lastRequest = await Devices.模拟PLC.确认号.ReadAsync();
        Devices.模拟PLC.请求号.ValueChanged += OnRequest;
        demo.EnableRequests();
        UI.Notify("模拟设备已就绪，请在扩展操作中点击「PLC 请求扫码」");
    }

    // 订阅 PLC 请求号，命令按钮仅改变模拟 PLC 寄存器，不从菜单直接调用扫码逻辑。
    private void OnRequest(uint request)
    {
        if (request == 0 || request == lastRequest) return;
        if (Interlocked.Exchange(ref busy, 1) != 0)
        {
            Log.Warn($"扫码忙，未受理请求 #{request}");
            return;
        }
        lastRequest = request;
        _ = ProcessAsync(request);
    }

    // 以下为演示协议。替换机型时，按相机实际的触发命令、标识和回包格式改写这里。
    private async Task<string?> ScanAsync(uint request)
    {
        string prefix = $"CODE,{request},";
        string noRead = $"NOREAD,{request}";
        if (timedOut)
        {
            // 仅因模拟相机在每个结果中回显唯一的请求号，才能丢弃迟到帧后安全继续。
            scanner.ResetRequestState();
            timedOut = false;
        }
        string frame = await scanner.RequestAsync($"TRIGGER,{request}", 1200,
            line => line == noRead || line.StartsWith(prefix, StringComparison.Ordinal), Stopping);
        if (frame == noRead) return null;

        string code = frame[prefix.Length..];
        if (code.Length is 0 or > 32 || code.Any(ch => ch is < '!' or > '~' or ','))
            throw new InvalidDataException("条码格式无效或超过 PLC 的 32 字节容量");
        return code;
    }

    private async Task ProcessAsync(uint request)
    {
        using var hold = Project.HoldConfiguration($"扫码请求 #{request} 正在执行");
        try
        {
            var plc = Devices.模拟PLC;
            Log.Info($"请求 #{request} · 触发视界相机");
            string? code = null;
            ushort status;
            try
            {
                code = await ScanAsync(request);
                status = code == null ? NoRead : Success;
            }
            catch (TimeoutException)
            {
                timedOut = true;
                status = CameraTimeout;
            }

            Stopping.ThrowIfCancellationRequested();
            if (await plc.请求号.ReadAsync() != request)
                throw new InvalidOperationException("PLC 请求号已变化");
            if (code != null)
            {
                await plc.条码.WriteAsync(code);
                if (await plc.条码.ReadAsync() != code)
                    throw new InvalidDataException("条码读回不一致");
            }

            // 结果号是提交标志。未读码和超时保留上次条码，PLC 只处理本次异常状态。
            await plc.结果码.WriteAsync(status);
            await plc.结果号.WriteAsync(request);
            long until = Environment.TickCount64 + 3000;
            while (await plc.确认号.ReadAsync() != request)
            {
                if (Environment.TickCount64 >= until)
                    throw new TimeoutException("未收到 PLC 确认，不能确定绑定结果");
                await Task.Delay(100, Stopping);
            }

            string outcome = status switch
            {
                Success => $"已绑定 {code}",
                NoRead => "未读码",
                _ => "相机超时"
            };
            Volatile.Write(ref busy, 0);
            demo.Finish(request);
            Log.Info($"请求 #{request} 已收尾 · {outcome}");
        }
        catch (OperationCanceledException) when (Stopping.IsCancellationRequested) { }
        catch (Exception e)
        {
            // 交付状态未知时禁止重发，避免另一块板覆盖尚未核对的条码。
            Log.Error($"请求 #{request} 中断 · {e.Message}。请核对模拟 PLC 状态后重启示例");
        }
    }

    public override void OnShutdown()
    {
        Devices.模拟PLC.请求号.ValueChanged -= OnRequest;
        demo.Dispose();
    }
}
