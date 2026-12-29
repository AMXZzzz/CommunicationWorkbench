using System.Globalization;
using System.Text.Json;

namespace Workbench.SDK;

/// <summary>新增设备时使用的名称、协议、连接地址、站号和字节序配置。</summary>
public sealed record DeviceConfig(string Name, string Protocol, string Endpoint, int Station = 1, string Order = "ABCD");

/// <summary>工作台中的通信设备，可查询连接状态和变量列表。</summary>
public class Device
{
    /// <summary>设备在工程中的唯一标识。</summary>
    public string Id { get; }
    /// <summary>设备显示名称。</summary>
    public string Name { get; }
    /// <summary>设备使用的通信协议。</summary>
    public string Protocol { get; }
    /// <summary>设备的连接地址。</summary>
    public string Endpoint { get; }
    /// <summary>设备的站号，区分共用同一通信端点的不同站。</summary>
    public string StationNumber { get; }
    /// <summary>设备当前是否在线。</summary>
    public bool IsConnected => DeviceCatalog.GetById(Id).connected;
    /// <summary>此设备配置的全部变量，包括自由协议通道。</summary>
    public IReadOnlyList<Variable> Variables => DeviceCatalog.GetById(Id).points;
    /// <summary>按定义点位的模板 ID 和模板内稳定标识查找本机唯一变量。包含或继承模板仍按原定义查找。</summary>
    public Variable<T> GetPoint<T>(string templateId, string slot)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(templateId);
        ArgumentException.ThrowIfNullOrWhiteSpace(slot);
        var matches=Variables.Where(p=>p.SlotTemplate==templateId && p.SlotKey==slot).Take(2).ToArray();
        if (matches.Length!=1 || matches[0] is not Variable<T> point)
            throw new InvalidOperationException($"{Name} · {templateId}/{slot} " +
                (matches.Length==0?"缺少模板点位":matches.Length>1?"模板点位重复":"模板点位类型不匹配"));
        return point;
    }
    /// <summary>当前连接异常的工作台诊断信息。连接正常时为空。</summary>
    public string LastError => DeviceCatalog.GetById(Id).lastError;
    private volatile string lastError="";
    private volatile bool connected;
    private readonly Variable[] points;

    internal Device(JsonElement data)
    {
        Id = data.Text("id"); Name = data.Text("name"); Protocol = data.Text("protocol");
        Endpoint = data.Text("endpoint"); connected = data.GetProperty("online").GetBoolean();
        StationNumber=data.TryGetProperty("station",out var station)?station.ToString():"1";
        points = data.GetProperty("points").EnumerateArray().Select(p => Variable.Create(Id, p)).ToArray();
    }
    /// <summary>按设备标识创建已配置设备的访问入口。</summary>
    protected Device(string id)
    {
        var source = DeviceCatalog.GetById(id);
        Id = id; Name = source.Name; Protocol = source.Protocol; Endpoint = source.Endpoint; points = source.points;
        StationNumber=source.StationNumber;
    }
    internal void SetOnline(bool value,string reason)
    {
        lastError=reason;
        connected=value;
        if(!value) foreach(var point in points)
        {
            point.Invalidate();
            if (point is RawChannel channel) channel.Disconnected(reason);
        }
    }
    /// <summary>向工作台请求连接设备。通过 IsConnected 确认在线状态。</summary>
    public Task<CommunicationResult> ConnectAsync() => Session.Request(new { op="connect", id=Id });
    /// <summary>向工作台请求断开设备连接。</summary>
    public Task<CommunicationResult> DisconnectAsync() => Session.Request(new { op="disconnect", id=Id });
}

/// <summary>查询工作台设备或添加新设备。</summary>
public class DeviceCatalog
{
    private static volatile Dictionary<string, Device> devices = new();
    /// <summary>枚举工程中的所有设备，包括离线设备。</summary>
    public static IEnumerable<Device> GetAll() => devices.Values;
    /// <summary>按设备标识查找设备。标识不存在时抛出异常。</summary>
    public static Device GetById(string id) => devices[id];
    /// <summary>将设备配置添加到工作台并返回新设备。</summary>
    public static async Task<Device> AddAsync(DeviceConfig config)
    {
        var result = await Session.Request(new { op="add", config }).ConfigureAwait(false);
        return GetById(result.Value);
    }
    internal static void Load(JsonElement values)
    {
        var next = new Dictionary<string, Device>();
        foreach (var item in values.EnumerateArray())
        {
            var id = item.Text("id");
            next[id] = devices.TryGetValue(id, out var prior) ? prior : new Device(item);
            next[id].SetOnline(item.GetProperty("online").GetBoolean(), item.Text("state") is "reconnecting" or "error" ? item.Text("lastError") : "");
        }
        devices = next;
        Variables.Load(next.Values.SelectMany(d => d.Variables));
    }
}

/// <summary>按变量标识查询工程中的变量。</summary>
public static partial class Variables
{
    private static volatile Dictionary<string,Variable> all = new();
    internal static void Load(IEnumerable<Variable> items) => all = items.ToDictionary(p => p.Id);
    /// <summary>枚举所有设备的变量。</summary>
    public static IEnumerable<Variable> GetAll() => all.Values;
    /// <summary>按变量标识查找变量。</summary>
    public static Variable GetById(string id) => all[id];
    /// <summary>按变量标识查找指定类型的变量。类型必须与配置一致。</summary>
    public static Variable<T> GetById<T>(string id) => (Variable<T>)all[id];
}

/// <summary>设备变量的配置、缓存值和读写操作。</summary>
public abstract class Variable
{
    /// <summary>变量在工程中的唯一标识。</summary>
    public string Id { get; }
    /// <summary>变量所属设备的唯一标识。</summary>
    public string DeviceId { get; }
    /// <summary>变量显示名称。</summary>
    public string Name { get; }
    /// <summary>变量配置的设备地址。</summary>
    public string Address { get; }
    /// <summary>工作台中配置的数据类型，例如 Bool、Int16 或自由协议。</summary>
    public string DataType { get; }
    /// <summary>变量配置的小数位数。</summary>
    public int Decimals { get; }
    /// <summary>变量的工程单位，例如 mm。</summary>
    public string Unit { get; }
    /// <summary>变量的访问方式，例如 RO、WO、RW 或 RAW。</summary>
    public string Access { get; }
    /// <summary>套用到设备的模板 ID。</summary>
    public string TemplateId { get; }
    /// <summary>定义此点位的模板 ID，含被其他模板包含的点位。</summary>
    public string SlotTemplate { get; }="";
    /// <summary>模板定义中的稳定点位标识，不依赖地址、名称或新建变量的随机 ID。</summary>
    public string SlotKey { get; }="";
    /// <summary>读取缓存值。首次使用按需同步工作台缓存，不发起设备通信。离线或没有有效读数时返回 null。</summary>
    public object? Value
    {
        get
        {
            if (!DeviceCatalog.GetById(DeviceId).IsConnected) return null;
            lock (gate)
            {
                if (!observed && !Global && !Session.Stop.IsCancellationRequested)
                {
                    Seed(Session.OpenCache(Id));
                    observed=pinned=true;
                }
                return cached;
            }
        }
    }
    private readonly object gate = new();
    private bool observed, pinned;
    private bool Global => this is RawChannel ? Session.AllFrames : Session.AllReadings;
    private volatile object? cached;
    private Action<Sample,bool>? sampled;
    private Action<object?>? changed;
    internal event Action<Sample,bool>? Sampled
    {
        add => Change(ref sampled,value,true);
        remove => Change(ref sampled,value,false);
    }
    internal bool HasSubscribers => sampled!=null;
    internal void Deliver(Sample sample,bool changed) => sampled?.Invoke(sample,changed);
    private protected virtual bool HasHandlers => sampled!=null || changed!=null;
    private protected void Change<THandler>(ref THandler? field,THandler? handler,bool add) where THandler : Delegate
    {
        lock (gate)
        {
            field=(THandler?)(add ? Delegate.Combine(field,handler) : Delegate.Remove(field,handler));
            SyncWatch();
        }
    }
    private protected void RefreshWatch() { lock (gate) SyncWatch(); }
    private void SyncWatch()
    {
        var enabled=HasHandlers;
        if (Global || pinned || observed==enabled || Session.Stop.IsCancellationRequested) return;
        Session.Send(new {op="watch",key=Id,enabled});
        observed=enabled;
    }
    /// <summary>当前是否有有效缓存值。读取 Value 前可先检查此属性。</summary>
    public bool HasValue => Value != null;
    /// <summary>缓存值发生变化时触发，参数为新的缓存值，可能为 null。工程停止时自动解除订阅。</summary>
    public event Action<object?>? Changed
    {
        add => Change(ref changed,value,true);
        remove => Change(ref changed,value,false);
    }
    internal virtual void ClearHandlers()
    {
        sampled = null;
        changed = null;
    }
    internal Variable(string device, JsonElement item)
    {
        Id=item.Text("key"); DeviceId=device; Name=item.Text("name"); Address=item.Text("address");
        DataType=item.Text("kind"); Unit=item.Text("unit"); Access=item.Text("access");
        Decimals=item.GetProperty("decimals").GetInt32();
        TemplateId=item.TryGetProperty("templateId",out var template)?template.GetString()??"":"";
        var slot=item.TryGetProperty("slotId",out var part)?part.GetString()??"":"";
        if (slot.Length!=0)
        {
            try
            {
                var pair=JsonSerializer.Deserialize<string[]>(slot);
                if (pair is [{Length:>0} owner,{Length:>0} key]) { SlotTemplate=owner; SlotKey=key; }
            }
            catch (JsonException) { /* Legacy free-form IDs cannot match a template point. */ }
        }
    }
    /// <summary>向设备请求读取普通变量。自由协议通道请订阅 FrameReceived。</summary>
    public async Task<object> ReadAsync() => Parse((await ReadWithResultAsync().ConfigureAwait(false)).Value);
    /// <summary>读取普通变量并返回回执，Value 为工作台读数文本。失败抛出 CommunicationException。</summary>
    public Task<CommunicationResult> ReadWithResultAsync() => Session.Request(new { op="read", key=Id });
    /// <summary>写入普通变量并返回回执，Value 为提交值，不代表设备回读。失败抛出 CommunicationException。</summary>
    public Task<CommunicationResult> WriteAsync(object value) => Session.Request(new { op="write", key=Id,
        value=value is byte[] b ? Convert.ToHexString(b) : Convert.ToString(value, CultureInfo.InvariantCulture) });
    internal abstract object Parse(string text);
    internal void Invalidate() => cached=null;
    internal void Seed(string? value) => cached=value==null ? null : Parse(value);
    internal virtual void NotifyChanged(object? value)
    {
        if (changed is {} handler) Session.Callback(()=>handler(value),nameof(Changed));
    }
    internal bool Update(string? value, out object? next)
    {
        next = value == null ? null : Parse(value);
        // A sample arriving just after the cache reply must be applied after
        // its baseline. Do not hold this lock while invoking user handlers.
        lock (gate)
        {
            if (Equals(cached,next) || (cached is byte[] a && next is byte[] b && a.AsSpan().SequenceEqual(b))) return false;
            cached = next;
        }
        NotifyChanged(next);
        return true;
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
        point.Seed(item.GetProperty("value").GetString());
        return point;
    }
}

/// <summary>提供强类型读写和数值变化通知的设备变量。</summary>
public class Variable<T> : Variable
{
    internal Variable(string id, JsonElement item) : base(id,item) { }
    /// <summary>读取当前缓存值，不发起设备通信。HasValue 为 false 时抛出 InvalidOperationException。</summary>
    public new T Value => base.Value is T v ? v : throw new InvalidOperationException(Name+" 没有有效读数，请先读取");
    /// <summary>向设备读取普通变量并返回指定类型的值。自由协议通道请订阅 FrameReceived。</summary>
    public new async Task<T> ReadAsync() => (T)await base.ReadAsync().ConfigureAwait(false);
    /// <summary>向设备写入指定类型的值。自由协议通道请使用 SendAsync。</summary>
    public Task<CommunicationResult> WriteAsync(T value) => base.WriteAsync(value!);
    /// <summary>收到与缓存不同的有效值时触发，回调参数为新值。工程停止时自动解除订阅。</summary>
    public event Action<T>? ValueChanged
    {
        add => Change(ref valueChanged,value,true);
        remove => Change(ref valueChanged,value,false);
    }
    private Action<T>? valueChanged;
    private protected override bool HasHandlers => valueChanged!=null || base.HasHandlers;
    internal override void ClearHandlers()
    {
        base.ClearHandlers();
        valueChanged = null;
    }
    internal override object Parse(string text)
    {
        if (typeof(T)==typeof(bool)) return text.ToUpperInvariant() switch {
            "ON" or "TRUE" or "1" => true, "OFF" or "FALSE" or "0" => false, _ => throw new FormatException(text)
        };
        if (typeof(T)==typeof(byte[])) return Convert.FromHexString(text.Replace(" ",""));
        return Convert.ChangeType(text,typeof(T),CultureInfo.InvariantCulture);
    }
    internal override void NotifyChanged(object? value)
    {
        base.NotifyChanged(value);
        if (value is T data && valueChanged is {} handler)
            Session.Callback(()=>handler(data),nameof(ValueChanged));
    }
}

/// <summary>自由协议收发通道。支持主动上报事件，也可在打开后按请求等待匹配的回复帧。</summary>
public sealed partial class RawChannel : Variable<string>
{
    internal RawChannel(string id, JsonElement item) : base(id,item) { }
    /// <summary>每帧触发一次，参数为完整报文文本。连续相同报文也会触发。工程停止时自动解除订阅并释放通道。</summary>
    public event Action<string>? FrameReceived
    {
        add => Change(ref frameReceived,value,true);
        remove => Change(ref frameReceived,value,false);
    }
    private Action<string>? frameReceived;
    private protected override bool HasHandlers => pending!=null || frameReceived!=null || base.HasHandlers;
    internal void Frame(string text) => frameReceived?.Invoke(text);
    internal override void ClearHandlers()
    {
        base.ClearHandlers();
        frameReceived = null;
    }
    /// <summary>打开自由协议通道。先连接设备，若需主动上报则先订阅 FrameReceived。</summary>
    public Task<CommunicationResult> StartAsync() => Session.Request(new { op="rawStart", key=Id });
    /// <summary>停止收发并释放当前工程占用的自由协议通道。</summary>
    public async Task<CommunicationResult> StopAsync()
    {
        var result=await Session.Request(new { op="rawStop", key=Id }).ConfigureAwait(false);
        Disconnected("自由协议通道已关闭");
        return result;
    }
    /// <summary>通过已打开的通道发送报文，回执 Value 为发送字节数文本，不代表对端已处理。失败抛出 CommunicationException。</summary>
    /// <param name="text">要发送的文本或十六进制字节串。</param>
    /// <param name="hex">为 true 时按十六进制解析，例如 02 41 03。默认发送文本。</param>
    public Task<CommunicationResult> SendAsync(string text, bool hex=false) => TransmitAsync(text, hex, null);
}

internal static class JsonFields
{
    internal static string Text(this JsonElement json, string key) => json.GetProperty(key).GetString()!;
}
