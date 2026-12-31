.pragma library
.import "TemplateCatalog.js" as Catalog
.import "MesObservations.js" as Mes
.import "../../../remote/endpoints.js" as Endpoints

// The Web template reader accepts case-insensitive property names, including WPF's JSON.
const templateKeys=new Map(["templates","id","name","includes","includesBase","baseId","points","slots","dataType",
                            "access","length","note","address","slotId","decimals","readOnly"].map(k=>[k.toLowerCase(),k]))
function fields(value,canonicalKeys) {
    if (Array.isArray(value)) return value.map(v=>fields(v,canonicalKeys))
    if (!value || typeof value !== "object") return value
    const result=Object.create(null)
    for (const key of Object.keys(value)){
        const name=canonicalKeys instanceof Map && canonicalKeys.get(key.toLowerCase()) || key.charAt(0).toLowerCase()+key.slice(1)
        result[name]=fields(value[key],canonicalKeys)
    }
    return result
}
function list(value,name) {
    if (!Array.isArray(value)) throw Error(name+"应为列表")
    return value
}
function required(value,label) {
    if (typeof value!=="string" || !value.trim()) throw Error(label+"为空")
    return value
}
function accessOf(value,readOnly) {
    if (readOnly) return "RO"
    if (value==null) return "RW"
    const access={"0":"RW","1":"RO","2":"WO","R/W":"RW",R:"RO",W:"WO",RW:"RW",RO:"RO",WO:"WO",
                  READWRITE:"RW",READONLY:"RO",WRITEONLY:"WO"}[String(value).toUpperCase()]
    if (!access) throw Error("未知的读写方向："+value)
    return access
}
function precision(value) {
    const n=Number(value??0)
    if (!Number.isInteger(n)||n<0||n>6) throw Error("小数位须为 0 至 6")
    return n
}
function variable(v) {
    const kind=v.dataType==="Raw"?"自由协议":v.dataType
    if (!Catalog.validKind(kind) && kind!=="自由协议") throw Error("无法识别变量类型："+kind)
    const raw=v.rawOptions||{}, key=required(v.id,"变量 ID")
    return {key:key,deviceId:required(v.routeId||v.deviceId,"变量所属设备"),name:required(v.name,"变量名称"),
            kind:kind,address:v.address||"",unit:v.unit||"",note:v.note||v.description||"",category:v.category||"",
            access:kind==="自由协议"?"RAW":accessOf(v.access,v.readOnly),decimals:precision(v.decimals),
            byteLength:v.length||Catalog.lengths[kind]||(kind==="StringFp"?32:2),period:v.scanRateMs??200,poll:!!v.polling,
            templateId:v.templateId||"",slotId:v.slotId||"",rxStart:raw.receiveStart||"",rxEnd:raw.receiveEnd??"0D 0A",
            txStart:raw.sendStart||"",txEnd:raw.sendEnd||"",rxHex:!!raw.receiveHex,txHex:!!raw.sendHex,
            split:raw.split!==false,payload:raw.payload||""}
}
function exportVariable(v) {
    const row={Id:v.key,RouteId:v.deviceId,Name:v.name,Address:v.address,DataType:v.kind==="自由协议"?"Raw":v.kind,
               Access:{RO:1,WO:2}[v.access]||0,Length:v.byteLength,Polling:!!v.poll,ScanRateMs:v.period,Unit:v.unit,
               Decimals:v.decimals||0,Note:v.note||"",Category:v.category||null,TemplateId:v.templateId||"",SlotId:v.slotId||""}
    if(row.DataType==="Raw")row.RawOptions={ReceiveStart:v.rxStart,ReceiveEnd:v.rxEnd,SendStart:v.txStart,SendEnd:v.txEnd,
                                           Split:v.split!==false,ReceiveHex:!!v.rxHex,SendHex:!!v.txHex,Payload:v.payload}
    return row
}
function parseTemplatePack(text) {
    // Older WPF exports can contain comments and a trailing comma. Preserve quoted notes and paths.
    const source=String(text).replace(/^\uFEFF/,"")
    let json
    try {json=JSON.parse(source)}
    catch(error){
        const quotedOrComment=/"(?:\\.|[^"\\])*"|\/\/[^\r\n]*|\/\*[\s\S]*?\*\//g
        const clean=source.replace(quotedOrComment,token=>token[0]==='"'?token:" ")
                          .replace(/"(?:\\.|[^"\\])*"|,\s*(?=[}\]])/g,token=>token[0]==='"'?token:"")
        json=JSON.parse(clean)
    }
    return templates(json)
}
function templates(json) {
    const data=fields(json,templateKeys), items=list(Array.isArray(data)?data:data.templates,"模板")
    const generic=items.find(t=>t?.name==="通用启停控制")
    const ids=new Set()
    return items.map(t=>{
        const native=t.points!==undefined
        if(native && t.slots!==undefined)throw Error("模板同时包含 points 和 Slots，请明确需要导入的格式")
        const id=t.id==null || (typeof t.id==="string" && !t.id.trim())?
                 (native?Catalog.idOf({name:required(t.name,"模板名称")}):Catalog.uid("template")):required(t.id,"模板 ID")
        if(ids.has(id))throw Error("模板 ID 重复："+id)
        ids.add(id)
        const parent=native && (t.baseId || (t.includesBase?Catalog.idOf(generic || {name:"通用启停控制"}):""))
        const includes=list(t.includes||(parent?[parent]:[]),"模板引用").map(ref=>required(ref,"引用 ID"))
        const names=new Set()
        const sourceSlots=native?list(t.points,"功能槽").map(p=>{
            if(!Array.isArray(p))throw Error("Qt 模板功能槽应为数组")
            return {name:p[0],dataType:p[1],length:p[2],access:({"只读":"RO","可读写":"RW","只写":"WO"})[p[3]]||p[3],
                    note:p[4],address:p[5],slotId:p[6]||("legacy:"+encodeURIComponent(p[0])),decimals:p[7]}
        }):list(t.slots??[],"功能槽")
        const points=sourceSlots.map(s=>{
            const name=required(s.name,"功能名称"), code=name.toLowerCase()
            if(typeof s.dataType==="number"){
                const types=["Bool","Int16","UInt16","Int32","UInt32","Int64","UInt64","Float","Double","String","Hex","StringFp"]
                s.dataType=types[s.dataType]
                if(typeof s.access==="number"){
                    const perm=["ReadOnly","WriteOnly","ReadWrite"][s.access]
                    if(!perm)throw Error("未知的 WPF 读写方向："+s.access)
                    s.access=perm
                }
            }
            if(names.has(code)||!Catalog.validKind(s.dataType))throw Error("功能名称重复或类型无效："+name)
            names.add(code)
            return [name,s.dataType,Catalog.lengths[s.dataType]||s.length||16,Catalog.accessLabels[accessOf(s.access,s.readOnly)],
                    s.note||"",s.address||"",s.slotId||("web:"+encodeURIComponent(name)),precision(s.decimals)]
        })
        return {id:id,name:required(t.name,"模板名称"),includes:includes,baseId:includes[0]||"",points:points}
    })
}
function exportTemplates(records) {
    return {Schema:"ck.device-template.v1",Templates:Catalog.normalize(records).map(t=>({
        Id:t.id,Name:t.name,Includes:t.includes,Slots:t.points.map(p=>({
            Name:p[0],DataType:p[1],Length:p[2],Access:{RW:"ReadWrite",RO:"ReadOnly",WO:"WriteOnly"}[Catalog.access(p[3])],
            Note:p[4],Address:p[5],SlotId:p[6],Decimals:p[7]||0}))}))}
}
function device(d,profiles) {
    const transport=String(d.transportKind||"Tcp").toLowerCase()
    if(transport!=="tcp"&&transport!=="serial")throw Error("未知连接方式："+d.transportKind)
    const id=required(d.routeId,"设备 ID"), protocol=required(d.protocolId,"设备协议")
    const profile=profiles?.[protocol]
    let endpoint
    if(profile?.direct){
        if(transport!=="tcp")throw Error(protocol+" 仅支持 TCP")
        const host=required(d.address,"设备地址")
        const path=profile.opcUa && d.endpointPath ? d.endpointPath : ""
        if(path && (!path.startsWith("/") || Endpoints.splitTcpEndpoint(host,profile).path))throw Error("OPC UA 路径无效或重复")
        const address=Endpoints.tcpFields(profile,host+path,d.port)
        if(address.error)throw Error(id+" · "+address.error)
        endpoint=address.endpoint
    }else if(transport==="serial"){
        const parity={none:"N",even:"E",odd:"O",mark:"M",space:"S"}[String(d.parity||"None").toLowerCase()]
        if(!parity)throw Error("串口校验位无效："+id)
        const stop={one:"1",onepointfive:"1.5",two:"2","1":"1","1.5":"1.5","2":"2"}[String(d.stopBits||"1").toLowerCase()]
        if(!stop)throw Error("串口停止位无效："+id)
        endpoint=required(d.serialPort,"串口")+" · "+(d.baudRate||9600)+" "+(d.dataBits||profile?.bits||8)+parity+stop
    }else{
        let host=required(d.address,"设备地址")
        if(host.includes(":")&&!host.startsWith("["))host="["+host+"]"
        const port=String(d.port ?? Endpoints.defaultTcpPort(profile)).trim()
        if(port && !Endpoints.validTcpPort(port))throw Error("TCP 端口无效："+id)
        endpoint=port ? host+":"+Number(port) : host
    }
    const result={id:id,name:d.name||id,protocol:protocol,transport:transport,endpoint:endpoint,station:d.station||"1",
            order:d.byteOrder||profile?.order||"ABCD",minIoIntervalMs:d.minIoIntervalMs??(transport==="serial"?15:0)}
    if(profile?.direct)result.station="1"
    if(profile?.opcUa)result.order="ABCD"
    if (profile?.slot>=0) {
        result.rack=d.rack??0
        result.slot=d.slot??profile.slot
    }
    if(d.autoConnect!==undefined)result.autoConnect=d.autoConnect!==false
    if(d.timeoutMs!==undefined)result.timeoutMs=d.timeoutMs
    if(d.readGapRegisters!==undefined)result.readGapRegisters=d.readGapRegisters
    if(d.bitWriteMode!==undefined)result.bitWriteMode=d.bitWriteMode
    return result
}
function exportDevice(d,profiles) {
    const portPattern=/^([^\s·,]+)(?:\s*[·, ]\s*(\d+)\s+([5-8])([NEOMS])(1\.5|1|2))?$/i
    const endpoint=String(d.endpoint||"").trim(), protocol=d.protocol
    const profile=profiles?.[protocol]
    const serial=d.transport?d.transport.toLowerCase()==="serial":Endpoints.prefersSerial(profile,endpoint)
    const row={RouteId:d.id,Name:d.name,ProtocolId:protocol,TransportKind:serial?"Serial":"Tcp",
        Address:"",Port:0,SerialPort:"",BaudRate:0,DataBits:8,Parity:"None",StopBits:"1",
        Station:String(d.station==="—"?"":d.station??""),ByteOrder:d.order||profile?.order||"ABCD",MinIoIntervalMs:d.minIoIntervalMs??(serial?15:0)}
    if(serial) {
        const m=portPattern.exec(endpoint)
        if(!m)throw Error(d.name+" · 串口参数无效")
        row.SerialPort=m[1];row.BaudRate=Number(m[2]||9600);row.DataBits=Number(m[3]||profile?.bits||8)
        row.Parity={N:"None",E:"Even",O:"Odd",M:"Mark",S:"Space"}[(m[4]||"N").toUpperCase()];row.StopBits=m[5]||"1"
    }else{
        const address=Endpoints.tcpFields(profile,endpoint,"")
        if(address.error)throw Error(d.name+" · "+address.error)
        row.Address=address.host;row.Port=Number(address.port)
        if(address.path)row.EndpointPath=address.path
    }
    if(d.rack!==undefined)row.Rack=d.rack
    if(d.slot!==undefined)row.Slot=d.slot
    if(d.autoConnect!==undefined)row.AutoConnect=d.autoConnect
    if(d.timeoutMs!==undefined)row.TimeoutMs=d.timeoutMs
    if(d.readGapRegisters!==undefined)row.ReadGapRegisters=d.readGapRegisters
    if(d.bitWriteMode!==undefined)row.BitWriteMode=d.bitWriteMode
    return row
}
const kpiFields=[["output","班次产量"],["target","目标产量"],["yield","良率"],["cycle","节拍"]]
const alarmOperators=["bitSet","bitClear","==","!=","<",">","on","off","<=",">="]
function exportLines(lines) {
    function mapping(values){
        const result={Run:values?.[0]??"1",Stop:values?.[1]??"0",Alarm:values?.[2]??"2"}
        if(values?.length>3){result.Manual=values[3]??"";result.Aging=values[4]??""}
        return result
    }
    function alarm(rule){
        const op=alarmOperators.indexOf(rule.op)
        if(op<0)throw Error("报警条件无法导出："+(rule.name||rule.id))
        const record={Id:rule.id,VariableId:rule.variableKey||"",Op:op,Operand:String(rule.threshold??"0"),Title:rule.name||"",Code:rule.code||"",
                      Critical:rule.severity==="alarm",Advice:rule.advice||""}
        if(rule.severity==="info")record.QtSeverity="info"
        return record
    }
    return lines.map(l=>{
        const record={Id:l.id,Name:l.name,ControllerRouteId:l.masterDeviceId||"",State:{VariableId:l.stateKey||""},StateMap:mapping(l.mapping),
            Alarms:(l.rules||[]).map(alarm),Params:(l.params||[]).map(p=>({Id:p.id,Name:p.name,Unit:p.unit||"",Decimals:p.precision||0,QtVariableKey:p.variableKey||""})),
            Stations:(l.stations||[]).map(s=>{
                const st={RouteId:s.deviceId||"",State:{VariableId:s.bindings?.state||""},StateMap:s.useLineMapping===false?mapping(s.mapping):null,
                    Alarms:(s.rules||[]).map(alarm),RelatedVariableIds:s.relatedKeys||[],SubValueVariableId:s.valueKey||"",
                    Params:Object.keys(s.paramBindings||{}).filter(id=>s.paramBindings[id]).map(id=>({ParamId:id,VariableId:s.paramBindings[id]})),
                    QtId:s.id,QtName:s.name,QtFollowDeviceName:!!s.followDeviceName}
                for(const role of ["Start","Stop","Reset"]){
                    const name=role.toLowerCase(),cmd=s.commands?.[name]
                    st[role]={VariableId:s.bindings?.[name]||"",WriteValue:String(cmd?.value??"1"),PulseMs:cmd?.mode==="pulse"?Number(cmd.pulseMs)||300:0}
                }
                return st
            }),
            Solo:(l.solos||[]).map(s=>({RouteId:s.deviceId,FieldVariableIds:(s.metrics||[]).map(m=>m.variableKey),QtId:s.id,QtName:s.name||"",QtMetrics:s.metrics||[]}))}
        const assigned=new Set()
        record.QtKpis=(l.kpis||[]).map(k=>{
            const match=kpiFields.find(([field,name])=>!assigned.has(field) && (k.id===field || k.id===l.id+"-"+field || k.name===name))
            if(match)assigned.add(match[0])
            return Object.assign({},k,{webField:match?.[0]||""})
        })
        for(const [field] of kpiFields){
            const k=record.QtKpis.find(v=>v.webField===field)
            record[field[0].toUpperCase()+field.slice(1)]={VariableId:k?.source==="variable"?k.variableKey||"":"",
                Constant:k?.source==="constant"?String(k.constant??""):"",Unit:k?.unit||""}
        }
        return record
    })
}
function parseLinePack(value,devices){
    let items=typeof value==="string"?JSON.parse(value):value
    if(items && !Array.isArray(items)){
        if((items.format==="CommunicationWorkbench.Lines" && items.version===1) || (!items.format && items.schema==="communicationkernel.lines.v1"))items=items.lines
        else if(!items.format && !items.schema && (Array.isArray(items.stations) || Array.isArray(items.Stations)))items=[items]
    }
    if(!Array.isArray(items) || !items.length)throw Error("请选择包含产线的 JSON 文件")
    return items[0]?.Stations!==undefined?lineRecords(items,devices):items
}
function lineRecords(records,devices) {
    const byId=new Map(devices.map(d=>[d.id,d]))
    return list(records,"产线").map(record=>{
        const l=fields(record)
        const stations=list(l.stations,"工站").map(s=>Object.assign({},s,{
            id:s.qtId||s.id,name:s.qtName||s.name||byId.get(s.routeId)?.name||s.routeId||"未绑定工站",
            followDeviceName:s.qtFollowDeviceName??true,valueKey:s.subValueVariableId||"",relatedKeys:s.relatedVariableIds||[]}))
        const solos=(l.solo||[]).map(s=>({id:s.qtId||s.id,deviceId:s.routeId,name:s.qtName||"",
            metrics:(s.fieldVariableIds||[]).map((key,i)=>Object.assign({},s.qtMetrics?.[i]?.variableKey===key?s.qtMetrics[i]:s.qtMetrics?.find(v=>v.variableKey===key),{variableKey:key}))}))
        const params=(l.params||[]).map(p=>Object.assign({},p,{variableKey:p.qtVariableKey||""}))
        const kpis=[]
        for(const [field,name] of kpiFields){
            const k=l[field]
            if(k && (k.variableId||String(k.constant??"")!==""))
                kpis.push({id:l.id+"-"+field,name:name,source:k.variableId?"variable":"constant",variableKey:k.variableId||"",
                           deviceId:k.variableId?l.controllerRouteId:"",constant:k.constant||"",unit:k.unit||""})
        }
        const customs=Array.isArray(l.qtKpis)?l.qtKpis.map(k=>{
            const metric=Object.assign({},k),canonical=l[k.webField];delete metric.webField
            if(canonical){
                const key=canonical.variableId||""
                if(key!==metric.variableKey)delete metric.deviceId
                metric.variableKey=key;metric.constant=canonical.constant??"";metric.unit=canonical.unit||""
                if(key)metric.source="variable";else if(String(metric.constant)!=="")metric.source="constant"
            }
            return metric
        }):kpis
        return Object.assign({},l,{stations:stations,solos:solos,params:params,kpis:customs,stateKey:l.state?.variableId||""})
    })
}
function project(pack,profiles) {
    // Materialize QVariantList sequences so the same converter also accepts native JavaScript arrays.
    pack=JSON.parse(JSON.stringify(pack))
    const devices=list(fields(pack.devices),"设备").map(d=>device(d,profiles))
    const variables=list(fields(pack.variables),"变量").map(variable)
    const library=templates(pack.templates)
    const routeIds=new Set(devices.map(d=>d.id)), templateNames=new Map(library.map(t=>[t.id,t.name]))
    for (const row of variables) {
        if(!routeIds.has(row.deviceId))row.orphan=true
        if(row.templateId)row.templateName=templateNames.get(row.templateId)||row.templateId
    }
    for(const t of library){const definition=Catalog.resolve(library,t.id,true);if(definition.error)throw Error(definition.error)}
    const lines=lineRecords(pack.lines,devices)
    const result={format:"CommunicationWorkbench",version:1,devices:devices,variables:variables,templates:library,lines:lines}
    const history=list(pack["alarm-log"]||[],"报警记录").map((r,i)=>{
        const event=fields(r),field="web-alarm-log.json 第 "+(i+1)+" 条"
        const time=v=>typeof v==="string" && /^\d{4}-\d\d-\d\dT/.test(v)?Date.parse(v.replace(/(\.\d{3})\d+/,"$1")):NaN
        const raised=time(event.raisedAt),ended=time(event.clearedAt)
        if(!Number.isFinite(raised)||!Number.isFinite(ended)||ended<raised)throw Error(field+"发生或恢复时间无效")
        const severity=({"0":"warning","1":"alarm",warning:"warning",critical:"alarm"})[String(event.severity).toLowerCase()]
        if(!severity)throw Error(field+"报警级别无效")
        const id=required(event.id,field+"规则 ID")
        return {key:JSON.stringify(["Web",id,event.lineName,event.stationName]),name:required(event.title,field+"名称"),
                lineName:event.lineName||"",stationName:event.stationName||"",severity:severity,code:event.code||"",
                raisedAt:raised,endedAt:ended,reason:event.reason||"条件已恢复",source:"Web"}
    })
    if(history.length)result.importedAlarmHistory=Mes.mergeHistory(history,[])
    return result
}
