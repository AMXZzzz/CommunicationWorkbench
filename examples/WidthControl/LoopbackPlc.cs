using System.Buffers.Binary;
using System.IO;
using System.Net;
using System.Net.Sockets;
using Workbench.SDK;

namespace Workshop;

/// <summary>仅供回环演示的 Modbus TCP 从站。400001 至 400004 对应就绪、目标、当前位置和调宽命令。</summary>
internal sealed class LoopbackPlc : IDisposable
{
    private readonly Device device;
    private readonly TcpListener listener;
    private readonly short[] registers;
    private readonly int durationMs;
    private TcpClient? connection;
    private long started;
    private short origin;

    internal LoopbackPlc(Device device, int index)
    {
        this.device = device;
        var endpoint = IPEndPoint.Parse(device.Endpoint);
        if (!IPAddress.Loopback.Equals(endpoint.Address) || device.Protocol != "modbus-tcp")
            throw new InvalidOperationException("调宽演示只支持 127.0.0.1 上的 Modbus TCP 设备");
        listener = new TcpListener(endpoint) { ExclusiveAddressUse = true };
        listener.Start();
        short initial = (short)(1000 + index * 100);
        registers = [1, initial, initial, 0];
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
            registers[0] = (short)(1 - registers[0]);
            UI.Notify(device.Name + (registers[0] == 1 ? "已就绪" : "未就绪"));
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

    private byte[] Respond(byte[] request)
    {
        byte op = request[0];
        if (request.Length < 5) return [(byte)(op | 0x80), 3];
        int offset = BinaryPrimitives.ReadUInt16BigEndian(request.AsSpan(1));
        int count = BinaryPrimitives.ReadUInt16BigEndian(request.AsSpan(3));
        if (registers[3] == 1)
        {
            long elapsed = Math.Min(Environment.TickCount64 - started, durationMs);
            registers[2] = (short)(origin + (registers[1] - origin) * elapsed / durationMs);
        }
        if (op == 3 && count > 0 && offset + count <= registers.Length)
        {
            var bytes = new byte[2 + count * 2];
            bytes[0] = op;
            bytes[1] = (byte)(count * 2);
            for (int i = 0; i < count; i++)
                BinaryPrimitives.WriteInt16BigEndian(bytes.AsSpan(2 + 2 * i), registers[offset + i]);
            return bytes;
        }
        if (offset is 1 or 3 && (op == 6 || (op == 16 && count == 1 && request.Length == 8 && request[5] == 2)))
        {
            short value = BinaryPrimitives.ReadInt16BigEndian(request.AsSpan(op == 6 ? 3 : 6));
            if (offset == 3 && value == 1)
            {
                origin = registers[2];
                started = Environment.TickCount64;
            }
            registers[offset] = value;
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
