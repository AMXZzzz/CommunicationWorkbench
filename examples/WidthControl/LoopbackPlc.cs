using System.Buffers.Binary;
using System.IO;
using System.Net;
using System.Net.Sockets;
using Workbench.SDK;

namespace Workshop;

/// <summary>回环模拟从站。就绪可选离散输入或寄存器，开始调宽可独立选用线圈或寄存器。</summary>
internal sealed class LoopbackPlc : IDisposable
{
    private readonly Device device;
    private readonly TcpListener listener;
    private bool ready = true;
    private readonly bool readyBit;
    private readonly bool startBit;
    private readonly short[] registers;
    private readonly int durationMs;
    private TcpClient? connection;
    private long started;
    private short origin;

    internal LoopbackPlc(Device device, int index, bool readyBit, bool startBit)
    {
        this.device = device;
        this.readyBit = readyBit;
        this.startBit = startBit;
        var endpoint = IPEndPoint.Parse(device.Endpoint);
        if (!IPAddress.Loopback.Equals(endpoint.Address) || device.Protocol != "modbus-tcp")
            throw new InvalidOperationException("调宽演示只支持 127.0.0.1 上的 Modbus TCP 设备");
        listener = new TcpListener(endpoint) { ExclusiveAddressUse = true };
        listener.Start();
        short initial = (short)(1000 + index * 100);
        registers = [0, initial, initial, 0];
        durationMs = 1000 + index * 800;
    }

    internal async Task StartAsync(CancellationToken stopping)
    {
        _ = ServeAsync(stopping);
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(stopping);
        deadline.CancelAfter(TimeSpan.FromSeconds(8));
        await device.ConnectAsync();
        while (!device.IsConnected || connection == null) await Task.Delay(25, deadline.Token);
        UI.AddMenuItem("调宽模拟", "切换" + device.Name + "就绪", () =>
        {
            ready = !ready;
            UI.Notify(device.Name + (ready ? "已就绪" : "未就绪"));
        });
    }

    private async Task ServeAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            try
            {
                using var client = await listener.AcceptTcpClientAsync(token);
                connection = client;
                using var stream = client.GetStream();
                var header = new byte[7];
                while (!token.IsCancellationRequested)
                {
                    await stream.ReadExactlyAsync(header, token);
                    int length = BinaryPrimitives.ReadUInt16BigEndian(header.AsSpan(4)) - 1;
                    if (length is < 1 or > 253) break;
                    byte[] request = new byte[length];
                    await stream.ReadExactlyAsync(request, token);
                    var response = Respond(request);
                    BinaryPrimitives.WriteUInt16BigEndian(header.AsSpan(4), (ushort)(response.Length + 1));
                    await stream.WriteAsync(header, token);
                    await stream.WriteAsync(response, token);
                }
            }
            catch (Exception e) when (e is IOException or SocketException or OperationCanceledException or ObjectDisposedException)
            {
                if (token.IsCancellationRequested) return;
                Log.Warn(device.Name + " · 连接已断开");
            }
            finally { connection = null; }
        }
    }

    private void SetStart(short value)
    {
        if (registers[3] == 0 && value == 1)
        {
            origin = registers[2];
            started = Environment.TickCount64;
        }
        registers[3] = value;
    }

    private byte[] Respond(byte[] request)
    {
        byte op = request[0];
        if (request.Length < 5) return [(byte)(op | 0x80), 3];
        int offset = BinaryPrimitives.ReadUInt16BigEndian(request.AsSpan(1));
        int count = BinaryPrimitives.ReadUInt16BigEndian(request.AsSpan(3));
        // FC02 读离散输入。100001 从偏移 0 开始，首个输入位在数据字节的最低位。
        if (readyBit && op == 2 && offset == 0 && count == 1)
            return [2, 1, (byte)(ready ? 1 : 0)];
        // 线圈 000001。FC01 回读最低位，FC05 用 FF00 和 0000 表示置位和复位。
        if (startBit && offset == 0 && op == 1 && count == 1)
            return [1, 1, (byte)registers[3]];
        if (startBit && offset == 0 && op == 5)
        {
            if (request.Length != 5 || count is not (0xff00 or 0)) return [0x85, 3];
            SetStart((short)(count == 0xff00 ? 1 : 0));
            return request;
        }
        // 数值型示例刻意使用两个非零状态，1 为等待，2 为就绪。
        if (!readyBit) registers[0] = (short)(ready ? 2 : 1);
        if (registers[3] == 1)
        {
            long elapsed = Math.Min(Environment.TickCount64 - started, durationMs);
            registers[2] = (short)(origin + (registers[1] - origin) * elapsed / durationMs);
        }
        if (op == 3 && (!readyBit || offset >= 1) && count > 0 && offset + count <= (startBit ? 3 : registers.Length))
        {
            var bytes = new byte[2 + count * 2];
            bytes[0] = op;
            bytes[1] = (byte)(count * 2);
            for (int i = 0; i < count; i++)
                BinaryPrimitives.WriteInt16BigEndian(bytes.AsSpan(2 + 2 * i), registers[offset + i]);
            return bytes;
        }
        if ((offset == 1 || (!startBit && offset == 3)) &&
            (op == 6 || (op == 16 && count == 1 && request.Length == 8 && request[5] == 2)))
        {
            short value = BinaryPrimitives.ReadInt16BigEndian(request.AsSpan(op == 6 ? 3 : 6));
            if (offset == 3)
            {
                if (value is not (0 or 1)) return [(byte)(op | 0x80), 3];
                SetStart(value);
            }
            else registers[offset] = value;
            return request[..5];
        }
        return [(byte)(op | 0x80), 2];
    }

    public void Dispose()
    {
        connection?.Dispose();
        listener.Stop();
    }
}
