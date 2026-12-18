using System.Globalization;
using System.Text.Json;

namespace Workbench.SDK;

public sealed record DeviceConfig(string Name, string Protocol, string Endpoint, int Station = 1, string Order = "ABCD");

public class Device
{
    public string Id { get; }
    public string Name { get; }
    public string Protocol { get; }
    public string Endpoint { get; }
    public bool IsConnected => DeviceCatalog.GetById(Id).connected;
    public IReadOnlyList<Variable> Variables => DeviceCatalog.GetById(Id).points;
    private volatile bool connected;
    private readonly Variable[] points;

    internal Device(JsonElement data)
    {
        Id = data.Text("id"); Name = data.Text("name"); Protocol = data.Text("protocol");
        Endpoint = data.Text("endpoint"); connected = data.GetProperty("online").GetBoolean();
        points = data.GetProperty("points").EnumerateArray().Select(p => Variable.Create(Id, p)).ToArray();
    }
    protected Device(string id)
    {
        var source = DeviceCatalog.GetById(id);
        Id = id; Name = source.Name; Protocol = source.Protocol; Endpoint = source.Endpoint; points = source.points;
    }
    internal void SetOnline(bool value)
    {
        connected=value;
        if(!value) foreach(var point in points) point.Invalidate();
    }
    public Task ConnectAsync() => Session.Request(new { op="connect", id=Id });
    public Task DisconnectAsync() => Session.Request(new { op="disconnect", id=Id });
}

public class DeviceCatalog
{
    private static volatile Dictionary<string, Device> devices = new();
    public static IEnumerable<Device> GetAll() => devices.Values;
    public static Device GetById(string id) => devices[id];
    public static async Task<Device> AddAsync(DeviceConfig config)
    {
        var id = await Session.Request(new { op="add", config }).ConfigureAwait(false);
        return GetById(id);
    }
    internal static void Load(JsonElement values)
    {
        var next = new Dictionary<string, Device>();
        foreach (var item in values.EnumerateArray())
        {
            var id = item.Text("id");
            next[id] = devices.TryGetValue(id, out var prior) ? prior : new Device(item);
            next[id].SetOnline(item.GetProperty("online").GetBoolean());
        }
        devices = next;
        Variables.Load(next.Values.SelectMany(d => d.Variables));
    }
}

public static class Variables
{
    private static volatile Dictionary<string,Variable> all = new();
    internal static void Load(IEnumerable<Variable> items) => all = items.ToDictionary(p => p.Id);
    public static IEnumerable<Variable> GetAll() => all.Values;
    public static Variable GetById(string id) => all[id];
    public static Variable<T> GetById<T>(string id) => (Variable<T>)all[id];
}

public abstract class Variable
{
    public string Id { get; }
    public string DeviceId { get; }
    public string Name { get; }
    public string Address { get; }
    public string DataType { get; }
    public int Decimals { get; }
    public string Unit { get; }
    public string Access { get; }
    public object? Value => DeviceCatalog.GetById(DeviceId).IsConnected ? cached : null;
    private volatile object? cached;
    public bool HasValue => Value != null;
    public event Action<object?>? Changed;
    internal Variable(string device, JsonElement item)
    {
        Id=item.Text("key"); DeviceId=device; Name=item.Text("name"); Address=item.Text("address");
        DataType=item.Text("kind"); Unit=item.Text("unit"); Access=item.Text("access");
        Decimals=item.GetProperty("decimals").GetInt32();
    }
    public async Task<object> ReadAsync() => Parse(await Session.Request(new { op="read", key=Id }).ConfigureAwait(false));
    public Task WriteAsync(object value) => Session.Request(new { op="write", key=Id,
        value=value is byte[] b ? Convert.ToHexString(b) : Convert.ToString(value, CultureInfo.InvariantCulture) });
    internal abstract object Parse(string text);
    internal void Invalidate() => cached=null;
    internal void Update(string? value)
    {
        var next = value == null ? null : Parse(value);
        if (Equals(cached,next) || (cached is byte[] a && next is byte[] b && a.AsSpan().SequenceEqual(b))) return;
        cached = next;
        Changed?.Invoke(next);
    }
    internal static Variable Create(string device, JsonElement item)
    {
        Variable point = item.Text("kind") switch {
            "Int16" or "UInt16" or "Int32" or "UInt32" or "Int64" or "UInt64"
                when item.GetProperty("decimals").GetInt32()>0 => new Variable<decimal>(device,item),
            "Int16" => new Variable<short>(device,item), "UInt16" => new Variable<ushort>(device,item),
            "Int32" => new Variable<int>(device,item), "UInt32" => new Variable<uint>(device,item),
            "Int64" => new Variable<long>(device,item), "UInt64" => new Variable<ulong>(device,item),
            "Float" => new Variable<float>(device,item), "Double" => new Variable<double>(device,item),
            "Bool" => new Variable<bool>(device,item), "Hex" => new Variable<byte[]>(device,item),
            "自由协议" => new RawChannel(device,item), _ => new Variable<string>(device,item)
        };
        point.Update(item.GetProperty("value").GetString());
        return point;
    }
}

public class Variable<T> : Variable
{
    internal Variable(string id, JsonElement item) : base(id,item) { Observe(); }
    public new T Value => base.Value is T v ? v : throw new InvalidOperationException(Name+" 没有有效读数，请先读取");
    public new async Task<T> ReadAsync() => (T)await base.ReadAsync().ConfigureAwait(false);
    public Task WriteAsync(T value) => base.WriteAsync(value!);
    public event Action<T>? ValueChanged;
    internal override object Parse(string text)
    {
        if (typeof(T)==typeof(bool)) return text.ToUpperInvariant() switch {
            "ON" or "TRUE" or "1" => true, "OFF" or "FALSE" or "0" => false, _ => throw new FormatException(text)
        };
        if (typeof(T)==typeof(byte[])) return Convert.FromHexString(text.Replace(" ",""));
        return Convert.ChangeType(text,typeof(T),CultureInfo.InvariantCulture);
    }
    internal void Observe() => Changed += v => { if (v is T data) ValueChanged?.Invoke(data); };
}

public sealed class RawChannel : Variable<string>
{
    internal RawChannel(string id, JsonElement item) : base(id,item) { }
    public event Action<string>? FrameReceived;
    internal void Frame(string text) => FrameReceived?.Invoke(text);
    public Task StartAsync() => Session.Request(new { op="rawStart", key=Id });
    public Task StopAsync() => Session.Request(new { op="rawStop", key=Id });
    public Task SendAsync(string text, bool hex=false) => Session.Request(new { op="rawSend", key=Id, text, hex });
}

internal static class JsonFields
{
    internal static string Text(this JsonElement json, string key) => json.GetProperty(key).GetString()!;
}
