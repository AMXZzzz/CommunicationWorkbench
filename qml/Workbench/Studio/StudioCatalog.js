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


function validId(id) {
    return typeof id==="string" && /^[A-Za-z_][A-Za-z0-9_]{0,31}$/.test(id)
        && !/^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]|__proto__|prototype|constructor|Extensions_)$/i.test(id)
}
function entry(id){
    return "using Workbench.SDK;\n\nnamespace Workshop;\n\npublic sealed class "+id+" : Extension\n{\n    public override void OnStart()\n    {\n        Log.Info(\"工程已启动\");\n    }\n\n    public override void OnStop()\n    {\n        Log.Info(\"工程已停止\");\n    }\n}\n"
}
// Read old drafts once. Never write back to the legacy document tree.
function migrate(projects,previous) {
    const doc=previous?.documents
    if(!doc) return projects.map((p,i)=>{
        const source=previous?previous.drafts[i]:p.source
        if(typeof source!=="string")throw Error("草稿已损坏")
        return [{path:p.id+".cs",source}]
    })
    const paths=new Map(), entries=projects.map(()=>[])
    for(const n of doc.nodes){
        if(!entries[n.project] || paths.has(n.key))throw Error("文件树已损坏")
        const parent=paths.get(n.parentKey)
        if(!n.parentKey){
            if(!n.folder || n.key!=="p"+n.project)throw Error("工程目录已损坏")
            paths.set(n.key,{path:"",index:n.project})
            continue
        }
        if(!parent || parent.index!==n.project || /[\\/]/.test(n.name))throw Error("文件目录已损坏")
        const path=parent.path+n.name
        const source=n.folder?"":doc.sources[n.key]
        if(typeof source!=="string")throw Error("缺少源码 "+path)
        entries[n.project].push({path,folder:n.folder,source})
        paths.set(n.key,n.folder?{path:path+"/",index:n.project}:null)
    }
    return entries
}
