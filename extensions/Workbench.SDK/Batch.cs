namespace Workbench.SDK;

/// <summary>按请求顺序排列的逐项通信回执。部分失败时仍保留成功项。</summary>
public sealed record BatchResult(IReadOnlyList<CommunicationResult> Items)
{
    /// <summary>全部请求均已成功。</summary>
    public bool Success => Items.All(item => item.Success);
}

public static partial class Variables
{
    /// <summary>批量读取。各设备并行，同设备依次读取，Items 中的 Value 为本次读数文本。</summary>
    public static Task<BatchResult> ReadBatchAsync(params Variable[] points) =>
        Batch(points, p => p, p => p.ReadWithResultAsync());

    /// <summary>批量写入。单项失败继续下发其余项，不回滚已写入的值。</summary>
    public static Task<BatchResult> WriteBatchAsync(params (Variable Point, object Value)[] writes) =>
        Batch(writes, w => w.Point, w => w.Point.WriteAsync(w.Value));

    private static async Task<BatchResult> Batch<T>(T[] items, Func<T,Variable> point, Func<T,Task<CommunicationResult>> issue)
    {
        var results=new CommunicationResult[items.Length];
        var groups=items.Select((item,index)=>(item,index)).GroupBy(x=>point(x.item).DeviceId);
        await Task.WhenAll(groups.Select(async group => {
            foreach (var (item,index) in group)
            {
                try { results[index]=await issue(item).ConfigureAwait(false); }
                catch (CommunicationException e) { results[index]=e.Result; }
            }
        })).ConfigureAwait(false);
        return new BatchResult(results);
    }

    /// <summary>订阅指定变量的有效采样和自由协议帧。changesOnly 为真时只通知值变化。工程停止时自动解除，也可调用 Dispose 提前取消。</summary>
    public static IDisposable Subscribe(IEnumerable<Variable> points, Action<Sample> handler, bool changesOnly=false)
    {
        ArgumentNullException.ThrowIfNull(handler);
        var selected=points.Distinct().ToArray();
        void Deliver(Sample sample,bool changed)
        {
            if (!changesOnly || changed) Session.Callback(()=>handler(sample),nameof(Subscribe));
        }
        foreach (var p in selected) p.Sampled+=Deliver;
        return new Registration(()=>{ foreach (var p in selected) p.Sampled-=Deliver; });
    }
}

internal sealed class Registration(Action remove) : IDisposable
{
    private Action? cleanup=remove;
    public void Dispose() => Interlocked.Exchange(ref cleanup,null)?.Invoke();
}
