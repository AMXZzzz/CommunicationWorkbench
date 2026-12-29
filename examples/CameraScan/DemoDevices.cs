using System.Buffers.Binary;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using Workbench.SDK;

namespace Workshop;

/// <summary>仅用于本机回环。菜单模拟 PLC 上的工件到位，C# 与两台设备之间仍走真实 TCP 报文。</summary>
internal sealed class DemoDevices : IDisposable
{
    private enum Scene { Normal, Repeat, NoRead, Timeout }
    private readonly TcpListener camera = Listener(Devices.视界相机, "raw-tcp");
    private readonly TcpListener plc = Listener(Devices.模拟PLC, "modbus-tcp");
    private TcpClient? cameraClient, plcClient;
    private readonly object gate = new();
    private readonly byte[] registers = new byte[116 * 2];
    private uint request;
    private bool busy, triggered, codeWritten, statusWritten;
    private Scene scene;
    private int serial;
    private string lastCode = "";

    private static TcpListener Listener(Device device, string protocol)
    {
        var ep = IPEndPoint.Parse(device.Endpoint);
        if (device.Protocol != protocol || !ep.Address.Equals(IPAddress.Loopback) || ep.Port == 0 ||
            ep.ToString() != device.Endpoint || device.IsConnected)
            throw new InvalidOperationException($"{device.Name} 必须是未连接的 127.0.0.1 本机 {protocol} 设备");
        return new TcpListener(ep) { ExclusiveAddressUse = true };
    }

    public async Task StartAsync(CancellationToken stopping)
    {
        // 两个本机端口都独占成功后，才允许工作台连接。端口冲突直接终止。
        camera.Start();
        plc.Start();
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(stopping);
        deadline.CancelAfter(TimeSpan.FromSeconds(8));
        await Devices.视界相机.ConnectAsync();
        await Devices.模拟PLC.ConnectAsync();
        cameraClient = await camera.AcceptTcpClientAsync(deadline.Token);
        plcClient = await plc.AcceptTcpClientAsync(deadline.Token);
        cameraClient.NoDelay = plcClient.NoDelay = true;
        _ = ServeAsync("模拟相机", CameraAsync, cameraClient, stopping);
        _ = ServeAsync("模拟 PLC", PlcAsync, plcClient, stopping);
        while (!Devices.视界相机.IsConnected || !Devices.模拟PLC.IsConnected)
            await Task.Delay(25, deadline.Token);
    }

    public void EnableRequests()
    {
        UI.AddCommand("PLC 请求扫码", () => Request(Scene.Normal));
        UI.AddMenuItem("扫码测试", "重复上次条码", () => Request(Scene.Repeat));
        UI.AddMenuItem("扫码测试", "模拟未读码", () => Request(Scene.NoRead));
        UI.AddMenuItem("扫码测试", "模拟响应超时", () => Request(Scene.Timeout));
    }

    private void Request(Scene mode)
    {
        lock (gate)
        {
            if (busy) { Log.Warn("扫码忙，未增加请求号"); return; }
            if (mode == Scene.Repeat && lastCode.Length == 0)
            {
                Log.Warn("请先执行一次正常扫码");
                return;
            }
            scene = mode;
            busy = true;
            triggered = codeWritten = statusWritten = false;
            BinaryPrimitives.WriteUInt32BigEndian(registers, ++request);
            Log.Info($"模拟 PLC 发起请求 #{request}");
        }
    }

    public void Finish(uint id)
    {
        lock (gate)
        {
            if (id == request && BinaryPrimitives.ReadUInt32BigEndian(registers.AsSpan(10)) == id)
                busy = false;
        }
    }

    // 这里模拟带请求号的 ASCII 协议，不代表实际机型的命令集。
    private async Task CameraAsync(NetworkStream stream, CancellationToken token)
    {
        using var reader = new StreamReader(stream, Encoding.ASCII, false, 512, true);
        uint late = 0;
        while (await reader.ReadLineAsync(token) is { } command)
        {
            string reply;
            lock (gate)
            {
                if (!busy || triggered || command != $"TRIGGER,{request}")
                    throw new InvalidDataException("触发命令无效或重复");
                triggered = true;
                reply = $"ACK,{request}\r\n";
                // 超时场景故意把前一轮迟到的结果放在下一轮 ACK 和有效结果之间。
                if (late != 0) reply += $"CODE,{late},LATE-000000\r\n";
                late = 0;
                if (scene == Scene.Timeout) late = request;
                else if (scene == Scene.NoRead) reply += $"NOREAD,{request}\r\n";
                else
                {
                    if (scene == Scene.Normal) lastCode = $"PCB-{++serial:D6}";
                    reply += $"CODE,{request},{lastCode}\r\n";
                }
            }
            await stream.WriteAsync(Encoding.ASCII.GetBytes(reply), token);
        }
    }

    private async Task PlcAsync(NetworkStream stream, CancellationToken token)
    {
        var header = new byte[7];
        while (!token.IsCancellationRequested)
        {
            await stream.ReadExactlyAsync(header, token);
            int length = BinaryPrimitives.ReadUInt16BigEndian(header.AsSpan(4)) - 1;
            if (length is < 1 or > 253) throw new InvalidDataException("Modbus TCP 长度无效");
            var pdu = new byte[length];
            await stream.ReadExactlyAsync(pdu, token);
            byte[] reply;
            lock (gate) reply = Respond(header[6], pdu);
            BinaryPrimitives.WriteUInt16BigEndian(header.AsSpan(4), (ushort)(reply.Length + 1));
            await stream.WriteAsync(header, token);
            await stream.WriteAsync(reply, token);
        }
    }

    // Modbus TCP，ABCD，保持寄存器从 400001 开始。只接受示例所需的读写范围。
    private byte[] Respond(byte station, byte[] pdu)
    {
        byte op = pdu[0];
        byte[] invalid = [(byte)(op | 0x80), 2];
        if (station != 1 || pdu.Length < 5) return invalid;
        int offset = BinaryPrimitives.ReadUInt16BigEndian(pdu.AsSpan(1));
        int count = BinaryPrimitives.ReadUInt16BigEndian(pdu.AsSpan(3));
        if (op == 3 && pdu.Length == 5 && count > 0 && offset + count <= 116)
            return [3, (byte)(count * 2), ..registers.AsSpan(offset * 2, count * 2)];
        if (!busy || !triggered || BinaryPrimitives.ReadUInt32BigEndian(registers.AsSpan(10)) == request)
            return invalid;

        if (op == 6 && pdu.Length == 5) count = 1;
        else if (op != 16 || pdu.Length != 6 + count * 2 || pdu[5] != count * 2) return invalid;
        var data = pdu.AsSpan(op == 6 ? 3 : 6);
        switch (offset, count)
        {
            case (100, 16): // 条码区
                if (scene is Scene.NoRead or Scene.Timeout ||
                    Encoding.ASCII.GetString(data).TrimEnd('\0') != lastCode) return invalid;
                codeWritten = true;
                break;
            case (2, 1): // 结果码
                int expected = scene switch { Scene.NoRead => 2, Scene.Timeout => 3, _ => 1 };
                if (BinaryPrimitives.ReadUInt16BigEndian(data) != expected || expected == 1 && !codeWritten)
                    return invalid;
                statusWritten = true;
                break;
            case (3, 2): // 结果号提交，本轮有效时才绑定条码或签收异常，最后更新确认号。
                if (!statusWritten || BinaryPrimitives.ReadUInt32BigEndian(data) != request) return invalid;
                if (codeWritten)
                    Log.Info($"模拟 PLC 绑定 #{request} · {Encoding.ASCII.GetString(registers, 200, 32).TrimEnd('\0')}");
                data.CopyTo(registers.AsSpan(10));
                break;
            default: return invalid;
        }
        data.CopyTo(registers.AsSpan(offset * 2));
        return pdu[..5];
    }

    private static async Task ServeAsync(string name, Func<NetworkStream, CancellationToken, Task> serve,
        TcpClient client, CancellationToken token)
    {
        try { await serve(client.GetStream(), token); }
        catch (Exception e)
        {
            if (!token.IsCancellationRequested) Log.Error($"{name} 已断开 · {e.Message}");
        }
        finally { client.Dispose(); }
    }

    public void Dispose()
    {
        cameraClient?.Dispose();
        plcClient?.Dispose();
        camera.Stop();
        plc.Stop();
    }
}
