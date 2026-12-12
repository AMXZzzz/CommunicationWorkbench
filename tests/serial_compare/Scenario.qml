import QtQuick
import Workbench.Domain

// Both builds use the same point table, commands and faults. The implementation
// of VarLiveSession, the working set and the transport comes from each build.
Item {
    id: bench
    property var routes: []
    property var states: []
    property var replies: []
    property var frames: []
    property var receipts: []
    property bool started: false
    property bool resumed: false
    property bool conflictRejected: false
    property int mismatches: 0
    property int checks: 0

    VarWorkingSet {
        id: points
        devices: bench.routes
        onConfigurationChanged: live.invalidate()
        onReadingRevisionChanged: if (options.mode === "poll") bench.checkRows()
    }
    VarLiveSession {
        id: live
        store: points
        devices: bench.routes
        runtime: backend
        onNotice: message => {
            if (message.includes("置位已确认")) runner.pulseConfirmed(options.stall)
        }
        onTerminalState: (active, pending, message, failed) => {
            if (failed) bench.fail(message)
            else if (active) live.sendRaw("PING", false)
        }
        onTerminalFrame: (text, hex) => {
            bench.frames.push(text)
            if (bench.frames.length === 3) settle.start()
        }
    }
    Timer { id: settle; interval: 60; onTriggered: bench.done() }
    Timer { id: warmup; interval: 1000; onTriggered: runner.recordFor(options.duration, options.stall) }
    Connections {
        target: runner
        function onEndWindow() { bench.done() }
    }
    Connections {
        target: backend
        ignoreUnknownSignals: true
        function onDeviceStateChanged(id, state, message) {
            bench.states.push([runner.now(), id, state, message])
            if (id === "odd") {
                if (state === "online") bench.fail("conflicting settings accepted")
                if (state === "error") bench.conflictRejected = true
                return
            }
            bench.routes = bench.routes.map(d => d.id === id ? Object.assign({}, d, {online: state === "online"}) : d)
            if (state === "failed" || state === "error") bench.fail(message)
            if (!bench.started && bench.routes.every(d => d.online)) {
                bench.started = true
                Qt.callLater(bench.start)
            } else if (options.mode === "drop" && state === "online" && !bench.resumed) {
                bench.resumed = true
                Qt.callLater(bench.issue, "recovered")
            }
        }
        function onVariableResult(id, token, op, value, error) {
            if (options.mode === "poll") bench.replies.push([runner.now(), id, value, error])
        }
        function onPollResult(id, key, generation, value, error, sampledAt) {
            if (options.mode === "poll") bench.replies.push([runner.now(), id, value, error])
        }
    }
    function checkRows() {
        for (const row of points.rows) {
            if (!row.lastReadValue) continue
            ++checks
            const parts = row.key.split("-")
            if (Math.floor(Number(row.lastReadValue) / 1000) !== Number(parts[0]) * 10 + Number(parts[1]))
                ++mismatches
        }
    }
    function fail(message) {
        runner.finish(JSON.stringify({error: message, states: states, receipts: receipts}))
    }
    function done() {
        if (options.mode === "poll") checkRows()
        runner.finish(JSON.stringify({states: states, receipts: receipts, frames: frames, replies: replies,
            conflictRejected: conflictRejected, shown: points.rows.map(r => [r.key, r.value, r.lastReadValue, r.error]),
            mismatches: mismatches, checks: checks}))
    }
    function issue(tag, key = "1-0", op = "read", value = "", pulse = 0) {
        const mode = options.mode
        if (!live.request(points.lookup(key), op, value, true, pulse, error => {
            receipts.push([tag, error, runner.now()])
            if (mode === "shared") {
                if (receipts.length === 2) Qt.callLater(bench.detachFirst)
                if (receipts.length === 3) settle.start()
                return
            }
            if (mode === "drop" ? tag === "recovered" :
                receipts.length === (mode === "fifo" ? 3 : mode === "late" ? 2 : 1)) settle.start()
        })) fail("request rejected: " + tag)
    }
    function detachFirst() {
        backend.disconnectDevice("s1")
        issue("remaining", "2-0")
    }
    function start() {
        switch (options.mode) {
        case "poll": warmup.start(); break
        case "shared":
            backend.connectDevice("odd", Object.assign({}, routes[0], {id: "odd", station: 3, endpoint: "COM234 · 9600 8N1"}))
            issue("first")
            issue("second", "2-0")
            break
        case "fifo":
            issue("before")
            issue("write", "1-0", "write", "437")
            issue("after")
            break
        case "pulse": issue("pulse", "1-0", "write", "1", 80); break
        case "noise": case "drop": issue("read"); break
        case "late": issue("timeout"); issue("next", "1-1"); break
        case "raw":
            if (!live.beginRaw(points.lookup("1-0"))) fail("raw request rejected")
            break
        default: fail("unknown mode")
        }
    }
    Component.onCompleted: {
        const config = [], rows = []
        const raw = options.mode === "raw"
        for (let s = 1; s <= options.stations; ++s) {
            const id = "s" + s
            config.push({id: id, name: id, protocol: options.protocol, transport: "serial",
                endpoint: (s === 1 ? "COM234" : "com234") + " · 19200 8N1", station: s, online: false, order: "ABCD",
                minIoIntervalMs: 15, timeoutMs: options.mode === "late" ? 120 : 800,
                autoReconnect: true, reconnectMs: 150})
            for (let i = 0; i < options.points; ++i) {
                const key = s + "-" + i
                rows.push({deviceId: id, name: key, key: key, kind: raw ? "自由协议" : "UInt16",
                    address: options.protocol === "panasonic-mewtocol" ? "DT" + i : String(40001 + i),
                    access: raw ? "RAW" : "RW", poll: options.mode === "poll", period: options.period,
                    rxStart: "02", rxEnd: "03", txStart: "02", txEnd: "03", split: true})
            }
        }
        routes = config
        points.load(rows)
        if (points.rows.length !== rows.length) { fail("invalid point table"); return }
        for (const device of config) backend.connectDevice(device.id, device)
    }
}
