using System.Collections.Concurrent;
using System.Text.Json;
using System.Threading.Channels;
using Workbench.SDK;

namespace Workbench.Host;

internal static partial class Program
{
    private const int ProtocolVersion=2;
    private static readonly object Writer=new();
    private static readonly ConcurrentDictionary<int,TaskCompletionSource<string?>> Baselines=new();

    // Only the final line write is serialized. No SDK/user serializer runs under the lock.
    internal static void Send(object packet)
    {
        var line=JsonSerializer.Serialize(packet);
        lock (Writer) output.WriteLine(line);
    }

    private static string? OpenCache(string key)
    {
        var ticket=Interlocked.Increment(ref sequence);
        var reply=new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        Baselines[ticket]=reply;
        try
        {
            Send(new {op="watch",key,enabled=true,ticket});
            return reply.Task.WaitAsync(TimeSpan.FromSeconds(5),Session.Stop.Token).GetAwaiter().GetResult();
        }
        finally { Baselines.TryRemove(ticket,out _); }
    }

    // Bound both outstanding messages and retained text. Do not silently discard
    // scanner frames, edge changes or samples when an extension stops consuming.
    private static readonly Channel<(Action Work,int Size)> Business=Channel.CreateBounded<(Action,int)>(
        new BoundedChannelOptions(4096) {SingleReader=true,SingleWriter=true});
    private static long queuedBytes;
    private static Task consumer=Task.CompletedTask;
    private static void Enqueue(Action work,int size=0)
    {
        if (stopping!=0) return;
        if (Interlocked.Add(ref queuedBytes,size)>16*1024*1024 || !Business.Writer.TryWrite((work,size)))
            throw new InvalidOperationException("扩展回调队列已满，请检查慢回调或缩小订阅范围");
    }
    private static async Task ConsumeAsync()
    {
        await foreach (var item in Business.Reader.ReadAllAsync().ConfigureAwait(false))
        {
            Interlocked.Add(ref queuedBytes,-item.Size);
            if (stopping!=0) break;
            Session.Callback(item.Work);
        }
    }

    private static void Deliver(JsonElement packet,string op,int size)
    {
        switch (op)
        {
            case "baseline":
                var ticket=packet.GetProperty("ticket").GetInt32();
                var text=packet.GetProperty("value").GetString();
                if (ticket!=0)
                {
                    // A first Value access can itself happen on the callback lane.
                    if (Baselines.TryGetValue(ticket,out var pending)) pending.TrySetResult(text);
                }
                else Enqueue(()=>Variables.GetById(packet.Text("key")).Seed(text),size);
                break;
            case "service": _=HandleService(packet); break;
            case "serviceCancel": Services.Cancel(packet.GetProperty("route").GetInt32()); break;
            case "uiAction":
                dispatcher.InvokeAsync(()=> { if (stopping==0) _=UI.RunAsync(packet.GetProperty("id").GetInt32()); });
                break;
            case "readings":
                Enqueue(()=>{
                    if (extension is not {} instance) return;
                    foreach (var item in packet.GetProperty("items").EnumerateArray())
                    {
                        if (stopping!=0) break;
                        try { Reading(instance,item,"reading"); }
                        catch (Exception e) { Log.Error(e.ToString()); }
                    }
                },size);
                break;
            default: Enqueue(()=>Dispatch(packet),size); break;
        }
    }
}
