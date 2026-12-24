// Shared by the desktop and browser. Keep the saved KPI order and point identities.
var stationMonitorLimit = 4

function stationMonitorPlan(line) {
    const byDevice = new Map(), general = []
    for (const st of line.stations || []) {
        if (st.deviceId) byDevice.set(st.deviceId, [])
    }
    for (const [index, k] of (line.kpis || []).entries()) {
        const group = k.source !== "constant" && byDevice.get(k.deviceId)
        if (group) group.push(Object.assign({}, k, {kpiIndex:index}))
        else general.push(k)
    }
    let maxRows = 0, problem = ""
    for (const st of line.stations || []) {
        const group = byDevice.get(st.deviceId)
        if (!group) continue
        // A former card subvalue often points at the same variable as a KPI.
        if (st.valueKey && !group.some(k => k.variableKey === st.valueKey))
            group.push({deviceId:st.deviceId, variableKey:st.valueKey, kpiIndex:-1})
        if (group.length > stationMonitorLimit && !problem)
            problem = st.name + " 的卡片监控最多 " + stationMonitorLimit + " 项，请移除多余项"
        if (group.length && group[0].kpiIndex !== -1)
            maxRows = Math.max(maxRows, Math.min(group.length, stationMonitorLimit))
    }
    return {byDevice, general, maxRows, problem}
}

// Shorten a repeated device name/model for display only. Keep the full custom label in the editor.
function stationMonitorLabel(name, deviceName) {
    const title = String(name || "").trim(), device = String(deviceName || "").trim()
    const model = device.split(/\s+/).pop()
    for (const prefix of [device, model]) {
        if (!prefix || !title.startsWith(prefix)) continue
        const rest = title.slice(prefix.length)
        if (/^[A-Za-z0-9]/.test(rest) || (prefix !== device && !/\d/.test(prefix))) continue
        return rest.replace(/^[\s·:：_-]+/, "") || title
    }
    return title
}

// Removing or replacing a KPI must not resurrect its duplicate subvalue.
function detachMonitorValue(line, metric) {
    if (metric.source === "constant" || !metric.variableKey) return
    for (const st of line.stations || []) {
        if (st.deviceId === metric.deviceId && st.valueKey === metric.variableKey) st.valueKey = ""
    }
}

function changeStationMonitor(line, station, entry, point, id) {
    const group = stationMonitorPlan(line).byDevice.get(station.deviceId) || []
    if (point && (point.deviceId !== station.deviceId || point.access === "WO" ||
            (!entry && group.length >= stationMonitorLimit) ||
            group.some(k => k.variableKey === point.key))) return
    if (entry) detachMonitorValue(line, entry)
    const index = entry?.kpiIndex ?? -1
    if (!point) {
        if (index >= 0) line.kpis.splice(index, 1)
        return
    }
    const metric = {source:"variable", deviceId:station.deviceId, variableKey:point.key,
                    name:point.name || point.address || point.key, unit:point.unit || ""}
    if (index >= 0) Object.assign(line.kpis[index], metric)
    else {
        if (!line.kpis) line.kpis = []
        line.kpis.push(Object.assign({id, constant:""}, metric))
    }
}
