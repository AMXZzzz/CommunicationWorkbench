using System.Text.Json;

namespace Workbench.SDK;

public abstract class Extension
{
    public CancellationToken Stopping => Session.Stop.Token;
    public virtual void OnStart() { }
    public virtual void OnStop() { }
    public virtual Task OnStartAsync() { OnStart(); return Task.CompletedTask; }
    public virtual Task OnStopAsync() { OnStop(); return Task.CompletedTask; }
}

public static class Project
{
    public static string Name { get; internal set; } = "";
    public static string Directory { get; internal set; } = "";
}

public static class Log
{
    public static void Info(string message) => Write("INF", message);
    public static void Warn(string message) => Write("WRN", message);
    public static void Error(string message) => Write("ERR", message);
    private static void Write(string level, string message) => Session.Send(new { op="log", level, message, business=true });
}

public static class Events
{
    private static readonly object Gate = new();
    private static readonly Dictionary<string,List<Action<JsonElement>>> Listeners = new();
    public static void Publish<T>(string topic, T value) =>
        Session.Send(new { op="event", topic, payload=JsonSerializer.Serialize(value) });
    public static IDisposable Subscribe<T>(string topic, Action<T> handler)
    {
        void Deliver(JsonElement data) => handler(data.Deserialize<T>()!);
        lock (Gate)
        {
            if (!Listeners.TryGetValue(topic, out var list)) Listeners.Add(topic, list = []);
            list.Add(Deliver);
        }
        return new Subscription(() => { lock (Gate) Listeners[topic].Remove(Deliver); });
    }
    internal static void Receive(string topic, JsonElement value)
    {
        Action<JsonElement>[] actions;
        lock (Gate) actions = Listeners.TryGetValue(topic, out var list) ? list.ToArray() : [];
        foreach (var action in actions) Session.Callback(() => action(value));
    }
    private sealed class Subscription(Action remove) : IDisposable
    {
        public void Dispose() => remove();
    }
}

public sealed record ExtensionInfo(string Name)
{
    public bool IsRunning => Session.Running.Contains(Name);
}

// Each host process owns one SDK session. Only the host has access to the transport.
internal static class Session
{
    internal static Action<object> Send = _ => throw new InvalidOperationException("未连接工作台");
    internal static Func<object,Task<string>> Request = _ => throw new InvalidOperationException("未连接工作台");
    internal static readonly CancellationTokenSource Stop = new();
    internal static volatile string[] Running = [];
    internal static void Callback(Action action)
    {
        try { action(); }
        catch (Exception e) { Log.Error(e.ToString()); }
    }
}
