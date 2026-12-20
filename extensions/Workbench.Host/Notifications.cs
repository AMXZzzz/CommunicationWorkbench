using System.Text.Json;
using Workbench.SDK;

namespace Workbench.Host;

internal static partial class Program
{
    private static bool samples, changes, frames;
    private static void ObserveOverrides(Type type)
    {
        bool Overrides(string name, Type argument) =>
            type.GetMethod(name, new[]{argument})?.DeclaringType != typeof(Extension);
        samples=Overrides(nameof(Extension.OnSample),typeof(Sample));
        changes=Overrides(nameof(Extension.OnValueChanged),typeof(Sample));
        frames=Overrides(nameof(Extension.OnFrameReceived),typeof(RawFrame));
    }

    // Never run user code on the pipe reader. Even a synchronous SDK call needs it to deliver replies.
    private static void Notify(Action<Extension> action) => dispatcher.InvokeAsync(() => {
        if (extension!=null && stopping==0) Session.Callback(()=>action(extension));
    });

    private static DateTimeOffset Time(JsonElement packet) =>
        DateTimeOffset.FromUnixTimeMilliseconds(packet.GetProperty("timestamp").GetInt64()).ToLocalTime();

    private static CommunicationResult Result(JsonElement p)
    {
        var ticket=p.GetProperty("ticket").GetInt32();
        var operation=p.Text("operation");
        var device=p.Text("deviceId");
        var key=p.Text("key");
        var address=p.Text("address");
        var now=Time(p);
        var message=p.Text("error");
        var error=message.Length==0 ? null : new Error(p.Text("code"),message,operation,device,key,address,now,ticket);
        return new(ticket,operation,device,key,address,p.Text("value"),now,p.GetProperty("elapsed").GetInt64(),error);
    }

    private static void Completed(Extension e, CommunicationResult result)
    {
        Session.Callback(()=>e.OnCommunicationCompleted(result));
        if (result.Operation=="write") Session.Callback(()=>e.OnWriteCompleted(result));
        if (result.Error!=null) Session.Callback(()=>e.OnError(result.Error));
    }

    private static void UpdateDevices(JsonElement items)
    {
        var before=DeviceCatalog.GetAll().ToDictionary(d=>d.Id,d=>(d.IsConnected,d.LastError));
        DeviceCatalog.Load(items);
        foreach (var device in DeviceCatalog.GetAll())
        {
            if (!before.TryGetValue(device.Id,out var old)) continue;
            var online=device.IsConnected;
            if (online!=old.IsConnected)
                Notify(e=>{ if (online) e.OnDeviceConnected(device); else e.OnDeviceDisconnected(device); });
            var reason=device.LastError;
            if (reason.Length>0 && reason!=old.LastError)
            {
                var error=new Error("Connection",reason,"link",device.Id,"","",DateTimeOffset.Now);
                Notify(e=>e.OnError(error));
            }
        }
    }

    private static void Reading(Extension e, JsonElement packet)
    {
        var point=Variables.GetById(packet.Text("key"));
        var op=packet.Text("op");
        var time=Time(packet);
        if (op=="channelError")
        {
            e.OnError(new Error("ChannelClosed",packet.Text("error"),"raw",point.DeviceId,point.Id,point.Address,time));
            return;
        }
        var text=packet.GetProperty("value").GetString();
        bool changed;
        object? value;
        try { changed=point.Update(text,out value); }
        catch (Exception ex) when (ex is FormatException or OverflowException or InvalidCastException)
        {
            point.Invalidate();
            e.OnError(new Error("Decode",ex.Message,op,point.DeviceId,point.Id,point.Address,time));
            return;
        }
        if (text==null)
        {
            // Direct read failures already have a request-specific reply.
            if (packet.GetProperty("polling").GetBoolean())
                e.OnError(new Error("PollFailed",packet.Text("error"),"poll",point.DeviceId,point.Id,point.Address,time));
            return;
        }
        if ((point.HasSubscribers || samples && op=="reading" || changes && changed) && value!=null)
        {
            var sample=new Sample(point,value,time);
            point.Deliver(sample,changed);
            if (samples && op=="reading") Session.Callback(()=>e.OnSample(sample));
            if (changes && changed) Session.Callback(()=>e.OnValueChanged(sample));
        }
        if (point is RawChannel channel && op=="frame")
        {
            var body=packet.Text("text");
            Session.Callback(()=>channel.Frame(body));
            if (frames) e.OnFrameReceived(new RawFrame(channel,body,packet.Text("hex"),time));
        }
    }
}
