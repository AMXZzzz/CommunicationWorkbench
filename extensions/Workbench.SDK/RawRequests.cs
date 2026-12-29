namespace Workbench.SDK;

public sealed partial class RawChannel
{
    private sealed class PendingRequest(Func<RawFrame,bool>? match, int timeoutMs)
    {
        // This tag travels over the local IPC only. The peer's correlation
        // field, when available, must still be checked by Match.
        internal readonly string Tag = Guid.NewGuid().ToString("N");
        internal readonly long ExpiresAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()+timeoutMs;
        internal readonly Func<RawFrame,bool>? Match = match;
        internal readonly TaskCompletionSource<RawFrame> Reply = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private readonly object requestGate = new();
    private volatile PendingRequest? pending;
    private bool sending, needsReset;

    /// <summary>发送一次，等待首个匹配的完整报文，返回其文本。先调用 StartAsync。不会重发或消费收帧事件。</summary>
    /// <param name="text">要发送的文本或十六进制字节串。起止符由通道配置添加。</param>
    /// <param name="timeoutMs">发送及等待回复的总超时，单位毫秒。超时抛出 TimeoutException。</param>
    /// <param name="match">在有序回调线程快速判断报文是否属于本次请求，缺省接受第一帧。</param>
    /// <param name="cancellationToken">取消等待。取消不能撤回已经发出的指令。</param>
    /// <param name="hex">按十六进制字节串发送。</param>
    public async Task<string> RequestAsync(string text, int timeoutMs, Func<string,bool>? match=null,
        CancellationToken cancellationToken=default, bool hex=false) =>
        (await RequestFrameAsync(text,timeoutMs,match==null ? null : f=>match(f.Text),
            cancellationToken,hex).ConfigureAwait(false)).Text;

    /// <summary>同 RequestAsync，匹配和返回的帧包含原始十六进制字节、文本和时间戳。同一通道的请求不排队。</summary>
    public async Task<RawFrame> RequestFrameAsync(string text, int timeoutMs, Func<RawFrame,bool>? match=null,
        CancellationToken cancellationToken=default, bool hex=false)
    {
        ArgumentNullException.ThrowIfNull(text);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(timeoutMs);
        using var lifetime=CancellationTokenSource.CreateLinkedTokenSource(cancellationToken,Session.Stop.Token);
        lifetime.Token.ThrowIfCancellationRequested();
        lifetime.CancelAfter(timeoutMs);
        var request=new PendingRequest(match,timeoutMs);
        lock (requestGate)
        {
            if (pending!=null || sending) throw new InvalidOperationException("通道正在处理另一笔请求");
            if (needsReset) throw new InvalidOperationException("上一笔请求结果未知，请确认协议已同步后调用 ResetRequestState()");
            pending=request;
        }

        bool dispatched=false, complete=false;
        try
        {
            RefreshWatch(); // Subscribe before rawSend, even when no frame handler is registered.
            lifetime.Token.ThrowIfCancellationRequested();
            dispatched=true;
            var send=TransmitAsync(text,hex,request);
            try { await send.WaitAsync(lifetime.Token).ConfigureAwait(false); }
            catch (OperationCanceledException)
            {
                // The IPC acknowledgement may arrive after the caller has stopped waiting.
                _=ObserveCompletionAsync(send);
                throw;
            }
            var result=await request.Reply.Task.WaitAsync(lifetime.Token).ConfigureAwait(false);
            lifetime.Token.ThrowIfCancellationRequested();
            complete=true;
            return result;
        }
        catch (CommunicationException ex) when (ex.Result.Error?.Code=="RequestExpired")
        {
            dispatched=false;
            throw new TimeoutException($"{Name} 请求超时，未发送",ex);
        }
        catch (OperationCanceledException) when (lifetime.IsCancellationRequested &&
            !cancellationToken.IsCancellationRequested && !Session.Stop.IsCancellationRequested)
        {
            throw new TimeoutException($"{Name} 等待匹配应答超时（{timeoutMs} ms）");
        }
        finally
        {
            lock (requestGate)
            {
                needsReset=dispatched && !complete;
                pending=null;
            }
            request.Reply.TrySetCanceled();
            _=request.Reply.Task.Exception; // A simultaneous disconnect can precede the send error.
            RefreshWatch();
        }
    }

    /// <summary>仅在已重新同步设备或下一笔能按唯一编号过滤迟到帧时调用。不会清空设备缓冲区或重发指令。</summary>
    public void ResetRequestState()
    {
        lock (requestGate)
        {
            if (pending!=null || sending) throw new InvalidOperationException("通道正在处理请求");
            needsReset=false;
        }
    }

    private async Task<CommunicationResult> TransmitAsync(string text, bool hex, PendingRequest? request)
    {
        lock (requestGate)
        {
            if (sending || pending!=request) throw new InvalidOperationException("通道正在处理另一笔请求");
            sending=true;
        }
        try
        {
            return await Session.Request(new {op="rawSend",key=Id,text,hex,
                requestTag=request?.Tag,expiresAt=request?.ExpiresAt}).ConfigureAwait(false);
        }
        finally { lock (requestGate) sending=false; }
    }

    private static async Task ObserveCompletionAsync(Task send) =>
        await send.ConfigureAwait(ConfigureAwaitOptions.SuppressThrowing);

    internal void AcceptResponse(string? tag, RawFrame frame)
    {
        var request=pending;
        if (request==null || request.Tag!=tag || request.Reply.Task.IsCompleted) return;
        try
        {
            if (request.Match?.Invoke(frame)!=false) request.Reply.TrySetResult(frame);
        }
        catch (Exception error) { request.Reply.TrySetException(error); }
    }

    internal void ChannelError(string? tag, string reason)
    {
        var request=pending;
        if (request!=null && request.Tag==tag) request.Reply.TrySetException(new IOException(reason));
    }
    internal void Disconnected(string reason) =>
        pending?.Reply.TrySetException(new IOException(string.IsNullOrEmpty(reason) ? "设备已断开" : reason));
}
