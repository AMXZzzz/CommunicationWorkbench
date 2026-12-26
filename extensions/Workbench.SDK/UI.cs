using System.Collections.Concurrent;

namespace Workbench.SDK;

/// <summary>在 Qt 工作台显示通知、对话框和操作入口。工程退出时自动清理。</summary>
public static class UI
{
    private static int sequence;
    private static readonly ConcurrentDictionary<int,Func<Task>> Actions=new();

    /// <summary>显示一条非阻塞的工作台通知。</summary>
    public static void Notify(string message) => Session.Send(new {op="notify",message});

    /// <summary>在工作台显示消息，等待用户关闭。</summary>
    public static async Task ShowMessageAsync(string message,string title="扩展消息") =>
        await Session.Invoke(new {op="message",title,message},default).ConfigureAwait(false);

    /// <summary>请求用户确认。取消或关闭时返回 false。</summary>
    public static Task<bool> ConfirmAsync(string message,string title="扩展确认") =>
        Workspace.Query<bool>(new {op="confirm",title,message});

    /// <summary>在任务中心和扩展操作菜单中添加快捷按钮，Dispose 移除。</summary>
    public static IDisposable AddCommand(string title,Action handler) => AddCommand(title,Sync(handler));
    /// <summary>添加异步快捷按钮。回调结束前禁用该按钮。</summary>
    public static IDisposable AddCommand(string title,Func<Task> handler) => Add("",title,handler);
    /// <summary>在扩展操作菜单的指定分组中添加菜单项，Dispose 移除。</summary>
    public static IDisposable AddMenuItem(string group,string title,Action handler) => AddMenuItem(group,title,Sync(handler));
    /// <summary>在指定分组中添加异步菜单项。回调结束前禁用该菜单项。</summary>
    public static IDisposable AddMenuItem(string group,string title,Func<Task> handler)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(group);
        return Add(group,title,handler);
    }

    private static Func<Task> Sync(Action handler)
    {
        ArgumentNullException.ThrowIfNull(handler);
        return ()=>{ handler(); return Task.CompletedTask; };
    }
    private static IDisposable Add(string group,string title,Func<Task> handler)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(title);
        ArgumentNullException.ThrowIfNull(handler);
        var id=Interlocked.Increment(ref sequence);
        Actions[id]=handler;
        Session.Send(new {op="uiRegister",id,title,group});
        return new Registration(()=>{
            Actions.TryRemove(id,out _);
            Session.Send(new {op="uiRemove",id});
        });
    }
    internal static async Task RunAsync(int id)
    {
        string error="";
        try
        {
            if (Actions.TryGetValue(id,out var action))
            {
                Task work;
                using (new Session.Timing(nameof(UI))) work=action();
                await work;
            }
        }
        catch (Exception e) { error=e.Message; Log.Error(e.ToString()); }
        finally { Session.Send(new {op="uiDone",id,error}); }
    }
}
