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
        Session.AllReadings=samples||changes;
        Session.AllFrames=frames||changes;
        Send(new {op="observe",samples,changes,frames,errors=Overrides(nameof(Extension.OnError),typeof(Error))});
    }

    // Never run user code on the pipe reader. Even a synchronous SDK call needs it to deliver replies.
    private static void Notify(Action<Extension> action) => Enqueue(() => {
        if (extension!=null && stopping==0) action(extension);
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
        Session.Callback(()=>e.OnCommunicationCompleted(result),nameof(Extension.OnCommunicationCompleted));
        if (result.Operation=="write") Session.Callback(()=>e.OnWriteCompleted(result),nameof(Extension.OnWriteCompleted));
        if (result.Error!=null) Session.Callback(()=>e.OnError(result.Error),nameof(Extension.OnError));
    }

    private static void Failed(Extension e,Error error) =>
        Session.Callback(()=>e.OnError(error),nameof(Extension.OnError));

    private static void UpdateDevices(JsonElement items)
    {
        var before=DeviceCatalog.GetAll().ToDictionary(d=>d.Id,d=>(d.IsConnected,d.LastError));
        DeviceCatalog.Load(items);
        foreach (var device in DeviceCatalog.GetAll())
        {
            if (!before.TryGetValue(device.Id,out var old)) continue;
            var online=device.IsConnected;
            if (online!=old.IsConnected)
                Notify(e=>{
                    if (online) Session.Callback(()=>e.OnDeviceConnected(device),nameof(Extension.OnDeviceConnected));
                    else
                    {
                        // Reapply the invalidation in sample order as well as immediately
                        // on the receiver, so older queued readings cannot revive it.
                        foreach (var point in device.Variables) point.Invalidate();
                        Session.Callback(()=>e.OnDeviceDisconnected(device),nameof(Extension.OnDeviceDisconnected));
                    }
                });
            var reason=device.LastError;
            if (reason.Length>0 && reason!=old.LastError)
            {
                var error=new Error("Connection",reason,"link",device.Id,"","",DateTimeOffset.Now);
                Notify(e=>Failed(e,error));
            }
        }
    }

    private static void Reading(Extension e, JsonElement packet,string op)
    {
        var point=Variables.GetById(packet.Text("key"));
        var time=Time(packet);
        if (op=="channelError")
        {
            if (point is RawChannel closed && packet.TryGetProperty("requestTag",out var tag))
                closed.ChannelError(tag.GetString(),packet.Text("error"));
            Failed(e,new Error("ChannelClosed",packet.Text("error"),"raw",point.DeviceId,point.Id,point.Address,time));
            return;
        }
        if (op=="frame" && point is RawChannel raw && packet.TryGetProperty("requestTag",out var requestTag))
            raw.AcceptResponse(requestTag.GetString(),new RawFrame(raw,packet.Text("text"),packet.Text("hex"),time));
        var text=packet.GetProperty("value").GetString();
        bool changed;
        object? value;
        try { changed=point.Update(text,out value); }
        catch (Exception ex) when (ex is FormatException or OverflowException or InvalidCastException)
        {
            point.Invalidate();
            Failed(e,new Error("Decode",ex.Message,op,point.DeviceId,point.Id,point.Address,time));
            return;
        }
        if (text==null)
        {
            // Direct read failures already have a request-specific reply.
            if (packet.GetProperty("polling").GetBoolean())
                Failed(e,new Error("PollFailed",packet.Text("error"),"poll",point.DeviceId,point.Id,point.Address,time));
            return;
        }
        if ((point.HasSubscribers || samples && op=="reading" || changes && changed) && value!=null)
        {
            var sample=new Sample(point,value,time);
            point.Deliver(sample,changed);
            if (samples && op=="reading") Session.Callback(()=>e.OnSample(sample),nameof(Extension.OnSample));
            if (changes && changed) Session.Callback(()=>e.OnValueChanged(sample),nameof(Extension.OnValueChanged));
        }
        if (point is RawChannel channel && op=="frame")
        {
            var body=packet.Text("text");
            Session.Callback(()=>channel.Frame(body),nameof(RawChannel.FrameReceived));
            if (frames) Session.Callback(()=>e.OnFrameReceived(new RawFrame(channel,body,packet.Text("hex"),time)),nameof(Extension.OnFrameReceived));
        }
    }
}
