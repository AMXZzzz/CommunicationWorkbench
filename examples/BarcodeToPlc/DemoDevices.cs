using System.Buffers.Binary;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using Workbench.SDK;

namespace Workshop;

/// <summary>仅用于本机演示。扫码枪和 PLC 分别在两个回环端口等待工作台连接。</summary>
internal sealed class DemoDevices : IDisposable
{
    private readonly TcpListener scanner = Listener(Devices.扫码枪);
    private readonly TcpListener plc = Listener(Devices.测试PLC);
    private TcpClient? scannerClient;
    private TcpClient? plcClient;
    private int sequence;
    private string last = "PCB-000001";

    private static TcpListener Listener(Device device)
    {
        var endpoint = IPEndPoint.Parse(device.Endpoint);
        if (!IPAddress.Loopback.Equals(endpoint.Address))
            throw new InvalidOperationException("模拟设备只允许使用 127.0.0.1");
        return new TcpListener(endpoint) { ExclusiveAddressUse = true };
    }

    public async Task StartAsync(CancellationToken stopping)
    {
        scanner.Start();
        plc.Start();
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(stopping);
        timeout.CancelAfter(TimeSpan.FromSeconds(8));
        await Devices.扫码枪.ConnectAsync();
        await Devices.测试PLC.ConnectAsync();
        scannerClient = await scanner.AcceptTcpClientAsync(timeout.Token);
        plcClient = await plc.AcceptTcpClientAsync(timeout.Token);
        while (!Devices.扫码枪.IsConnected || !Devices.测试PLC.IsConnected)
            await Task.Delay(25, timeout.Token);

        _ = ServePlcAsync(plcClient.GetStream(), stopping);
        UI.AddCommand("模拟扫码", () => SendAsync($"PCB-{++sequence:D6}"));
        UI.AddMenuItem("扫码测试", "重发上次条码", () => SendAsync(last));
    }

    private async Task SendAsync(string barcode)
    {
        last = barcode;
        byte[] bytes = Encoding.UTF8.GetBytes(barcode + "\r\n");
        await scannerClient!.GetStream().WriteAsync(bytes);
    }

    // 400101 是保持寄存器偏移 100。16 个寄存器可存放 32 字节的 UTF-8 文本。
    private static async Task ServePlcAsync(NetworkStream stream, CancellationToken stopping)
    {
        byte[] data = new byte[32];
        byte[] header = new byte[7];
        try
        {
            while (!stopping.IsCancellationRequested)
            {
                await stream.ReadExactlyAsync(header, stopping);
                int length = BinaryPrimitives.ReadUInt16BigEndian(header.AsSpan(4)) - 1;
                if (length is < 1 or > 253) throw new InvalidDataException("无效的 Modbus TCP 长度");
                byte[] request = new byte[length];
                await stream.ReadExactlyAsync(request, stopping);
                byte[] response;
                if (header[6] != 1 || length < 5 ||
                    BinaryPrimitives.ReadUInt16BigEndian(request.AsSpan(1)) != 100 ||
                    BinaryPrimitives.ReadUInt16BigEndian(request.AsSpan(3)) != 16)
                {
                    response = [(byte)(request[0] | 0x80), 2];
                }
                else if (request[0] == 0x10 && length == 38 && request[5] == data.Length)
                {
                    request.AsSpan(6).CopyTo(data);
                    response = request[..5];
                }
                else if (request[0] == 0x03 && length == 5)
                {
                    response = [0x03, (byte)data.Length, ..data];
                }
                else response = [(byte)(request[0] | 0x80), 1];

                BinaryPrimitives.WriteUInt16BigEndian(header.AsSpan(4), (ushort)(response.Length + 1));
                await stream.WriteAsync(header, stopping);
                await stream.WriteAsync(response, stopping);
            }
        }
        catch (Exception e) when (e is IOException or OperationCanceledException or ObjectDisposedException)
        {
            if (!stopping.IsCancellationRequested) Log.Error($"测试 PLC 连接已停止 · {e.Message}");
        }
    }

    public void Dispose()
    {
        scannerClient?.Dispose();
        plcClient?.Dispose();
        scanner.Stop();
        plc.Stop();
    }
}
