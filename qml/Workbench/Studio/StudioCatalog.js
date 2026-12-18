.pragma library

const builtins = ["Devices","Extensions","Variables","Log","Events","Project"]
const access = {RO:"只读", RW:"读写", WO:"只写", RAW:"收发"}
const keywords = new Set(("abstract as base bool break byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach goto if implicit in int interface internal is lock long namespace new null object operator out override params private protected public readonly ref return sbyte sealed short sizeof stackalloc static string struct switch this throw true try typeof uint ulong unchecked unsafe ushort using virtual void volatile while").split(" "))
function identifier(label) {
    const name = String(label).trim().replace(/[^a-zA-Z0-9_\u4e00-\u9fff]/g, "_")
    return /^[0-9]/.test(name) || keywords.has(name) ? "_" + name : name || "_"
}
function entries(rows, device) {
    const names = new Set(device?["Devices","GetById","GetAll","AddAsync"]:["Name","Id","Variables","IsConnected","Protocol","Endpoint","ConnectAsync","DisconnectAsync"])
    return rows.map(row => {
        const base = identifier(row.name)
        let name = base, n = 2
        while (names.has(name) || /^Route\d+$/.test(name)) name = base + "_" + n++
        names.add(name)
        return {name, row, info: device ? row.protocol :
            [row.address, row.kind, access[row.access] || ""].filter(Boolean).join("  ·  ")}
    })
}
function methods(names) {
    return names.map(name => ({name,info: name.endsWith(")") ? "方法" : "成员"}))
}
// Recognize a direct local reference in draft text. Full C# scope analysis belongs to Roslyn.
function expandAlias(chain, before) {
    const dot = chain.indexOf(".")
    if (dot < 1 || builtins.includes(chain.slice(0,dot))) return chain
    const pattern = /^\s*var\s+([a-zA-Z0-9_\u4e00-\u9fff]+)\s*=\s*((?:Devices|Extensions)\.[a-zA-Z0-9_.\u4e00-\u9fff]+)\s*;/gm
    let match, target = ""
    while ((match = pattern.exec(before)) !== null) {
        if (match[1] === chain.slice(0,dot)) target = match[2]
    }
    return target ? target + chain.slice(dot) : chain
}
function suggest(chain, devices, variablesFor, projects) {
    const parts = chain.split(".")
    const prefix = parts.pop().toLowerCase()
    const root = parts.join(".")
    let choices = []
    if (!root) choices = builtins.map(name => ({name,info:"工程对象"})).concat(
        "public private protected internal static sealed class record namespace using override async await void return string int bool double var foreach if else new".split(" ").map(name=>({name,info:"关键字"})))
    else if (root === "Devices") choices = devices.concat(methods(["GetAll()","GetById()","AddAsync()"]))
    else if (root === "Log") choices = methods(["Info()","Warn()","Error()"])
    else if (root === "Extensions") choices = projects.map(p=>({name:p.id==="Extensions"?"Extensions_":p.id,info:p.name+" · 扩展工程"}))
    else if (root === "Events") choices = methods(["Publish()","Subscribe()"])
    else if (root === "Variables") choices = methods(["GetAll()","GetById()"])
    else if (root === "Project") choices = methods(["Name","Directory"])
    else if (parts[0] === "Extensions" && parts.length===2) choices = methods(["Name","IsRunning"])
    else if (parts[0] === "Devices") {
        const device = devices.findIndex(d => d.name === parts[1])
        if (device < 0) return []
        const variables = variablesFor(device)
        if (parts.length===2) choices = variables.concat(methods(["IsConnected","Variables","ConnectAsync()","DisconnectAsync()"]))
        if (parts.length===3) {
            const v = variables.find(item => item.name === parts[2])?.row
            if (!v) return []
            if (v.access === "RAW") choices = methods(["FrameReceived","StartAsync()","SendAsync()","StopAsync()"])
            else {
                choices = methods(["Name","Address","DataType","Unit"])
                if (v.access !== "WO") choices.unshift(...methods(["Value","ReadAsync()","ValueChanged"]))
                if (v.access === "RW" || v.access === "WO") choices.push(...methods(["WriteAsync()"]))
            }
        }
    }
    return choices.filter(c => c.name.toLowerCase().startsWith(prefix))
}

function templates() {
    return [
        {id:"Collector", name:"数据采集", source:[
            "using Workbench.SDK;", "", "namespace Workshop;", "",
            "public sealed class Collector : Extension", "{",
            "    public override void OnStart()", "    {",
            "        // 从当前工程获取所有设备和变量",
            "        foreach (var device in Devices.GetAll())", "        {",
            "            if (!device.IsConnected) continue;", "",
            "            foreach (var point in device.Variables)",
            "                Log.Info($\"{point.Name} = {point.Value}\");",
            "        }", "    }", "}"
        ].join("\n")},
        {id:"Traceability", name:"扫码追溯", source:[
            "using Workbench.SDK;", "", "namespace Workshop;", "",
            "public sealed class Traceability : Extension", "{",
            "    public override void OnStart()", "    {",
            "        Events.Subscribe<string>(\"扫码完成\", OnBarcode);", "    }", "",
            "    private void OnBarcode(string barcode)", "    {",
            "        Log.Info($\"收到条码 {barcode}\");", "    }", "}"
        ].join("\n")},
        {id:"MesReporter", name:"MES 上报", source:[
            "using Workbench.SDK;", "", "namespace Workshop;", "",
            "public sealed class MesReporter : Extension", "{",
            "    public override void OnStart()", "    {",
            "        // 查看工程中的其他扩展实例",
            "        var source = Extensions.Traceability;", "        Log.Info(source.Name);", "    }", "}"
        ].join("\n")}
    ]
}
