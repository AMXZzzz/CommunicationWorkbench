.pragma library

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
const initializeComment="    /// <summary>每次启动时初始化一次。可在此订阅事件，方法返回后工程继续运行。</summary>"
function templates() {
    return [
        {id:"Collector", name:"数据采集", purpose:"接收扫码枪条码，逐帧发布「扫码完成」"},
        {id:"Traceability", name:"扫码追溯", purpose:"订阅「扫码完成」，写入测试 PLC 并回读核对"},
        {id:"MesReporter", name:"MES 上报", purpose:"查看扫码追溯工程信息，不自动上传数据", source:[
            "using Workbench.SDK;", "", "namespace Workshop;", "",
            "public sealed class MesReporter : Extension", "{",
            initializeComment, "    public override void OnInitialize()", "    {",
            "        // 查看工程中的其他扩展实例",
            "        var source = Extensions.Traceability;", "        Log.Info(source.Name);", "    }", "}"
        ].join("\n")}
    ]
}


function validId(id) {
    return typeof id==="string" && /^[A-Za-z_][A-Za-z0-9_]{0,31}$/.test(id)
        && !/^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]|__proto__|prototype|constructor|Extensions_)$/i.test(id)
}
function entry(id){
    return [
        "using Workbench.SDK;", "", "namespace Workshop;", "",
        "public sealed class "+id+" : Extension", "{",
        initializeComment, "    public override void OnInitialize()", "    {",
        '        Log.Info("工程初始化完成");', "    }", "",
        "    /// <summary>工程正常停止时执行，释放本工程持有的资源。</summary>",
        "    public override void OnShutdown()", "    {",
        '        Log.Info("工程清理完成");', "    }", "}", ""
    ].join("\n")
}
