using System.Collections.Concurrent;
using System.Globalization;
using Workbench.SDK;

namespace Workshop;

/// <summary>每次下发独立取工站。模板槽位确定职责，工作台负责实际目标写入。</summary>
public sealed class WidthControl : Extension
{
    internal const string Template = "yxd-mes-width";
    private readonly object gate = new();
    private readonly HashSet<string> lines = [];
    private readonly HashSet<Route> routes = [];
    private readonly ConcurrentDictionary<string, ushort> writing = new();
    private readonly record struct Route(string Protocol, string Endpoint, string Station);

    public override void OnInitialize()
    {
        // 持久化规则匹配模板槽位。重命名、换地址、新建工站都无需写入新的变量 ID。
        Hooks.Replace(Hooks.ParameterWrite, DispatchAsync, slotTemplate: Template, slotKey: "target");
        Hooks.Before(Hooks.ParameterWrite, RejectConfirm, slotTemplate: Template, slotKey: "confirm");
        Hooks.Before(Hooks.VariableWrite, Protect, slotTemplate: Template, slotKey: "target");
        Hooks.Before(Hooks.VariableWrite, Protect, slotTemplate: Template, slotKey: "confirm");
        Log.Info($"运行时调宽已就绪，共 {Lines.GetAll().Count} 条产线。仅响应已绑定目标宽度的工站。");
    }

    private static Task RejectConfirm(HookContext e)
    {
        e.Cancel("调宽确认字不能作为整线参数下发");
        return Task.CompletedTask;
    }

    private Task Protect(HookContext e)
    {
        if (e.SourceProject != Project.Name || !writing.TryGetValue(e.VariableId, out var value) ||
            e.Value != value.ToString(CultureInfo.InvariantCulture))
            e.Cancel("请通过 MES 监控下发整线宽度");
        return Task.CompletedTask;
    }

    private void Allow(string key, ushort? value)
    {
        if (value.HasValue) writing[key] = value.Value;
        else writing.TryRemove(key, out _);
    }

    private static Device[] Resolve(HookContext e, ProductionLine line)
    {
        var parameter = line.GetParameters().Single(p => p.Id == e.ParameterId);
        if (parameter.MasterVariableId.Length != 0 || e.Targets.Any(t => t.StationId.Length == 0))
            throw new InvalidOperationException("整线调宽只支持工站，请移除宽度的线主控绑定");
        var stations = line.GetStations().Where(s => s.ParameterBindings.ContainsKey(e.ParameterId))
            .ToDictionary(s => s.Id);
        if (stations.Count == 0 || stations.Count != e.Targets.Length)
            throw new InvalidOperationException("工站绑定发生变化，请重新核对");
        return e.Targets.Select(t =>
        {
            if (!stations.Remove(t.StationId, out var station) || station.DeviceId != t.DeviceId ||
                station.ParameterBindings[e.ParameterId] != t.VariableId)
                throw new InvalidOperationException($"{t.Name} · 调宽工站与参数绑定不一致");
            return Devices.GetById(t.DeviceId);
        }).ToArray();
    }

    private async Task<HookResult> DispatchAsync(HookContext e)
    {
        var line = Lines.GetById(e.LineId);
        var devices = Resolve(e, line);
        var axes = devices.Select(d => new Axis(d, Allow)).ToArray();
        var requested = devices.Select(d => new Route(d.Protocol, d.Endpoint.Trim().ToLowerInvariant(), d.StationNumber)).ToArray();
        if (requested.Distinct().Count() != requested.Length)
            return e.Fail($"{line.Name} · 同一设备重复绑定");
        for (int i = 0; i < axes.Length; ++i)
            if (e.Targets[i].VariableId != axes[i].Target.Id)
                return e.Fail($"{axes[i].Name} · 整线宽度必须绑定到本机模板的目标宽度");

        lock (gate)
        {
            if (lines.Contains(e.LineId)) return e.Fail($"{line.Name} · 本线正在调宽");
            if (routes.Overlaps(requested)) return e.Fail($"{line.Name} · 设备正在其他产线调宽");
            lines.Add(e.LineId);
            routes.UnionWith(requested);
        }

        var hold = Project.HoldConfiguration($"{line.Name} 正在调宽", e.LineId, e.ParameterId);
        void Release()
        {
            lock (gate)
            {
                routes.ExceptWith(requested);
                lines.Remove(e.LineId);
            }
            hold.Dispose();
        }

        bool handedOff = false;
        try
        {
            decimal width = decimal.Parse(e.Value, CultureInfo.InvariantCulture);
            await Task.WhenAll(axes.Select(a => a.CheckReadyAsync()));
            e.Cancellation.ThrowIfCancellationRequested();
            // 只转交一次。逐项核对真实回执，不允许其他扩展的替代结果冒充设备回执。
            var result = await e.NextAsync();
            if (!result.Success || result.Replaced) return result;
            if (result.Items is not { } items || items.Length != axes.Length ||
                items.Where((r, i) => !r.Success || r.StationId != e.Targets[i].StationId ||
                    r.DeviceId != devices[i].Id || r.VariableId != axes[i].Target.Id).Any())
                throw new InvalidOperationException("目标写入回执与工站不一致");
            bool[] move = await Task.WhenAll(axes.Select(a => a.CheckTargetAsync(width)));
            e.Cancellation.ThrowIfCancellationRequested();
            bool accepted = false;
            try
            {
                await Task.WhenAll(axes.Where((_, i) => move[i]).Select(a => a.RequestAsync()));
                accepted = true;
            }
            finally
            {
                // 离开当前 Hook 的调用范围。每条线独立等待，异常也只清除本轮申请过的确认字。
                using (ExecutionContext.SuppressFlow())
                    _ = Task.Run(() => MonitorAsync(line.Name, axes, width, accepted, Release));
                handedOff = true;
            }
            return result;
        }
        catch (Exception ex)
        {
            Log.Error($"{line.Name} · 调宽未全部确认，{ex.Message}");
            throw;
        }
        finally { if (!handedOff) Release(); }
    }

    private async Task MonitorAsync(string name, Axis[] axes, decimal width, bool accepted, Action release)
    {
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(Stopping);
            deadline.CancelAfter(TimeSpan.FromSeconds(60));
            await Task.WhenAll(axes.Select(a => a.FinishAsync(width, accepted, deadline.Token)));
            if (accepted) Log.Info($"{name} · {axes.Length} 站已核对 {width:0.0} mm，调宽握手结束。");
        }
        catch (OperationCanceledException) { Log.Error($"{name} · 调宽超时或工程停止，请核对工站实际状态。"); }
        catch (Exception ex) { Log.Error($"{name} · 调宽异常，{ex.Message}"); }
        finally { release(); }
    }
}
