.pragma library
.import "StudioCatalog.js" as Names
.import "../Domain/BindingCatalog.js" as Bindings

const types = {Bool:"bool",Int16:"short",UInt16:"ushort",Int32:"int",UInt32:"uint",
    Int64:"long",UInt64:"ulong",Float:"float",Double:"double",Hex:"byte[]"}

function snapshot(studio,includeNotes=false) {
    return studio.devices.map((d,i)=>{
        const row=d.row
        const points=studio.pointsFor(i).map(p=>{
            const r=p.row
            return {key:r.key,name:r.name,alias:p.name,address:r.address||"",unit:r.unit||"",kind:r.kind,decimals:Number(r.decimals||0),
                note:includeNotes ? r.note||"" : undefined,
                access:r.access,wire:JSON.stringify([Bindings.signalSignature(row,r),r.rxStart,r.rxEnd,r.txStart,r.txEnd,r.split,r.rxHex]),
                value:row.online && !r.error && !r.stale && r.observedAt && r.access!=="WO" ? String(r.value) : null}
        })
        return {id:row.id,name:row.name,alias:d.name,protocol:row.protocol,endpoint:row.endpoint||"",
            online:!!row.online,state:row.state||"",lastError:row.lastError||"",route:Bindings.routeSignature(row),points}
    })
}
function schema(devices) {
    return devices.map(d=>({id:d.id,route:d.route,name:d.name,
        points:d.points.map(p=>[p.key,p.wire,p.name,p.unit])}))
}
// Track the shared C# catalog and control configuration. Editing display-only
// metrics on the dashboard does not change the targets available to extensions.
function lineSchema(lines) {
    return (lines||[]).map(l=>({
        id:l.id,name:l.name,masterDeviceId:l.masterDeviceId,stateKey:l.stateKey,mapping:l.mapping,
        params:l.params,rules:l.rules,
        stations:(l.stations||[]).map(s=>({
            id:s.id,name:s.name,followDeviceName:s.followDeviceName,deviceId:s.deviceId,
            bindings:s.bindings,commands:s.commands,useLineMapping:s.useLineMapping,mapping:s.mapping,
            paramBindings:s.paramBindings,rules:s.rules
        }))
    }))
}
function literal(value) {
    return JSON.stringify(String(value)).replace(/\u2028/g,"\\u2028").replace(/\u2029/g,"\\u2029").replace(/\u0085/g,"\\u0085")
}

// Keep user-entered text on one C# comment line and escape it as XML text.
function summary(text) {
    const safe=String(text).replace(/[\u0000-\u001f\u0085\u2028\u2029\ufffe\uffff]+/g," ")
        .replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;")
    return "/// <summary>"+safe+"</summary>"
}

function pointSummary(device,point,valueType) {
    const parts=[device.name+" / "+point.name]
    if(point.access==="RAW") {
        parts.push("自由协议","调用 StartAsync() 开始接收，FrameReceived 返回完整报文")
    } else {
        if(point.address)parts.push("地址 "+point.address)
        parts.push(point.kind+"（"+valueType+"）",({RO:"只读",WO:"只写",RW:"可读写"})[point.access]||point.access)
        if(point.unit)parts.push("单位 "+point.unit)
        if(point.decimals>0)parts.push(point.decimals+" 位小数")
    }
    if(point.note)parts.push(point.note)
    return summary(parts.join(" · "))
}

function generateLines(lines,records,devices){
    function aliases(rows,reserved){
        const taken=new Set([reserved,"GetAll","GetById","Equals","GetHashCode","GetType","ToString","ReferenceEquals","MemberwiseClone","Finalize"])
        return rows.map(row=>{
            const base=Names.identifier(row.name)
            let alias=base,n=2
            while(taken.has(alias))alias=base+"_"+n++
            taken.add(alias)
            return "@"+alias
        })
    }
    const args=(...values)=>values.map(v=>literal(v||"")).join(", ")
    const names=aliases(records,"Lines")
    lines.push("", "    "+summary("产线目录。输入 Lines. 选择产线，再选择 Stations、Parameters 或控制指令。"),
        "    public static class Lines","    {")
    records.forEach((l,i)=>lines.push("        "+summary("产线「"+l.name+"」"),
        "        public static Line"+i+" "+names[i]+" { get; } = new();"))
    lines.push("        "+summary("枚举所有产线。"),
        "        public static IReadOnlyList<ProductionLine> GetAll() => new ProductionLine[] { "+names.join(", ")+" };",
        "        "+summary("按现场标识查找产线。"),
        "        public static ProductionLine GetById(string id) => GetAll().First(x => x.Id == id);","    }")
    records.forEach((l,i)=>{
        const stations=(l.stations||[]).map(s=>({id:s.id,deviceId:s.deviceId,
            name:s.followDeviceName?(devices.find(d=>d.id===s.deviceId)?.name||s.name):s.name}))
        const params=l.params||[],ss=aliases(stations,"StationSet"+i),ps=aliases(params,"ParameterSet"+i)
        lines.push("", "    "+summary("产线「"+l.name+"」的工站和参数。"),
            "    public sealed class Line"+i+" : ProductionLine","    {",
            "        internal Line"+i+"() : base("+args(l.id,l.name,l.masterDeviceId)+") { }",
            "        "+summary("选择本线工站。"),"        public StationSet"+i+" Stations { get; } = new();",
            "        "+summary("选择整线下发参数。"),"        public ParameterSet"+i+" Parameters { get; } = new();",
            "        /// <inheritdoc/>","        public override IReadOnlyList<Station> GetStations() => new Station[] { "+ss.map(s=>"Stations."+s).join(", ")+" };",
            "        /// <inheritdoc/>","        public override IReadOnlyList<LineParameter> GetParameters() => new LineParameter[] { "+ps.map(p=>"Parameters."+p).join(", ")+" };",
            "    }","","    "+summary(l.name+" 的工站目录。"),"    public sealed class StationSet"+i,"    {")
        stations.forEach((s,j)=>lines.push("        "+summary(l.name+" / "+s.name+" · 设备 "+s.deviceId),
            "        public Station "+ss[j]+" { get; } = new("+args(l.id,s.id,s.name,s.deviceId)+");"))
        lines.push("    }","","    "+summary(l.name+" 的参数目录。"),"    public sealed class ParameterSet"+i,"    {")
        params.forEach((p,j)=>lines.push("        "+summary(l.name+" / "+p.name+(p.unit?" · 单位 "+p.unit:"")),
            "        public LineParameter "+ps[j]+" { get; } = new("+args(l.id,p.id,p.name,p.unit)+");"))
        lines.push("    }")
    })
}

// One-time transfer of definitions saved by earlier workspaces. Names and
// types are checked before inserting them in C# source. Never rewrite an existing file.
function initialTopics(rows) {
    const problem=Names.topicProblem(rows)
    if(problem)throw Error(problem)
    const lines=["using Workbench.SDK;", "", "namespace Workshop;", "",
        summary("所有扩展工程共用的事件。用 Publish 发布，用 Subscribe 订阅。"),
        "public static class Topics", "{"]
    rows.forEach((row,i)=>{
        if(i)lines.push("")
        if(row.note)lines.push("    "+summary(row.note))
        lines.push("    public static readonly Topic<"+row.type+"> "+row.name+" = new(nameof("+row.name+"));")
    })
    lines.push("}","")
    return lines.join("\n")
}

function generate(devices,projects,records=[]) {
    const lines = [
        "// <auto-generated/>",
        "// Qt 根据设备、变量、产线和扩展工程自动生成此文件。请在 Qt 中修改配置，手动编辑会被覆盖。",
        "",
        "global using System;", "global using System.Collections.Generic;",
        "global using System.Linq;", "global using System.Threading;", "global using System.Threading.Tasks;",
        "global using Workshop;", "global using static Workbench.Generated.Catalog;", "using Workbench.SDK;",
        "", "namespace Workbench.Generated;", "",
        summary("当前现场工程的设备、变量、产线和扩展工程。事件由 Shared/Topics.cs 声明。"),
        "public static class Catalog", "{",
        "    "+summary("设备目录。输入 Devices. 选择设备，再输入点号选择变量。"),
        "    public sealed class Devices : DeviceCatalog", "    {"
    ]
    devices.forEach((d,i)=>{
        if(i)lines.push("")
        lines.push("        "+summary("设备「"+d.name+"」 · "+d.protocol+" · "+d.points.length+" 个变量"),
                   "        public static Route"+i+" @"+d.alias+" => new();")
    })
    lines.push("    }")
    devices.forEach((d,i)=>{
        lines.push("", "    "+summary("设备「"+d.name+"」的变量。通过 Devices."+d.alias+" 访问。"),
                   "    public sealed class Route"+i+" : Device", "    {",
                   "        internal Route"+i+"() : base("+literal(d.id)+") { }")
        for(const p of d.points) {
            const valueType=p.decimals>0 && /^U?Int/.test(p.kind)?"decimal":types[p.kind]||"string"
            const type=p.access==="RAW"?"RawChannel":"Variable<"+valueType+">"
            // The VS Code locator reads GetById from the property declaration line.
            lines.push("", "        "+pointSummary(d,p,valueType),
                       "        public "+type+" @"+p.alias+" => ("+type+")global::Workbench.SDK.Variables.GetById("+literal(p.key)+");")
        }
        lines.push("    }")
    })
    generateLines(lines,records,devices)
    lines.push("", "    "+summary("扩展工程目录。通过 IsRunning 查询工程是否正在运行。"),
               "    public static class Extensions", "    {")
    projects.forEach((p,i)=>{
        if(i)lines.push("")
        lines.push("        "+summary("工程「"+p.name+"」"+(p.purpose?" · "+p.purpose:"")),
                   "        public static ExtensionInfo @"+(p.id==="Extensions"?"Extensions_":p.id)+" => new("+literal(p.id)+");")
    })
    lines.push("    }","}","")
    return lines.join("\n")
}
