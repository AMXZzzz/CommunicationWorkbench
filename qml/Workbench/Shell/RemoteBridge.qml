import QtQml
import "../Domain/DeviceStatus.js" as Status
import "../Domain/MesObservations.js" as Observations
import "../Domain/WebExchange.js" as Exchange
import "../Domain/TemplateCatalog.js" as Templates
import "../../../remote/monitors.js" as Monitors

QtObject {
    id: bridge
    required property var workspace
    required property var variables
    property string rawOwner:""
    property string rawToken:""
    property double rawLastSeen:0
    property Timer rawLease:Timer{
        interval:5000;repeat:true;running:!!bridge.rawOwner
        onTriggered:if(Date.now()-bridge.rawLastSeen>20000)bridge.releaseRaw(bridge.rawOwner)
    }
    function releaseRaw(owner){
        if(rawOwner!==owner)return
        if(variables.remoteRawState().token===rawToken)variables.remoteStopRaw()
        rawOwner="";rawToken=""
    }
    property int serial:0
    property var receipts:({})
    property var lastConfiguration: null
    property var lastReadings: null

    // A client can reuse unchanged sections only within this session and host lifetime.
    readonly property string epoch:Date.now().toString(36)+"-"+Math.random().toString(36).slice(2)
    property int deviceVersion:0
    property int logVersion:0
    property int receiptVersion:0
    property int mesVersion:0
    property int pointVersion:0
    readonly property Connections projectEvents:Connections {
        target:bridge.workspace
        function onDevicesDataChanged(){++bridge.deviceVersion}
        function onReloaded(){++bridge.pointVersion;++bridge.mesVersion}
    }
    readonly property Connections variableEvents:Connections {
        target:bridge.variables
        function onVariableRowsChanged(){++bridge.pointVersion}
    }
    readonly property Connections logEvents:Connections {
        target:bridge.workspace.logs
        function onCountsChanged(){++bridge.logVersion}
    }
    readonly property Connections mesEvents:Connections {
        target:bridge.workspace.workflow
        function onDowntimeChanged(){if(bridge.workspace.lineRecords.length)++bridge.mesVersion}
        function onActiveAlarmsChanged(){++bridge.mesVersion}
        function onHistoryChanged(){++bridge.mesVersion}
        function onHoldsChanged(){++bridge.mesVersion}
        function onLastOutcomeChanged(){++bridge.mesVersion}
        function onPendingGroupsChanged(){++bridge.mesVersion}
    }

    function configuration() {
        const devices=workspace.devicesData, points=variables.configuredRows
        const lines=workspace.lineRecords, templates=workspace.templateRecords, history=workspace.importedAlarmHistory
        const prior=lastConfiguration
        if(prior && prior.points===points && prior.lines===lines && prior.templates===templates && prior.history===history && prior.guards===workspace.hooks?.guards) {
            if(prior.devices===devices)return prior
            if(sameContent(prior.document.devices,devices.map(workspace.deviceConfig))) {
                prior.devices=devices
                return prior
            }
        }
        const doc=workspace.document()
        const snapshot={devices:devices,points:points,lines:lines,templates:templates,history:history,guards:workspace.hooks?.guards,document:doc,
            revision:Qt.md5("field"+JSON.stringify(doc)),
            lineCatalog:prior && prior.devices===devices && prior.points===points ? prior.lineCatalog : Qt.md5(JSON.stringify([doc.devices,doc.variables])),
            templateIssues:prior && prior.templates===templates ? prior.templateIssues : resolveIssues(Templates.normalize(doc.templates))}
        lastConfiguration=snapshot
        return snapshot
    }
    function readings() {
        const rows=variables.variableRows
        const revision=variables.readingRevision
        if(lastReadings && lastReadings.source===rows && lastReadings.revision===revision)return lastReadings.values
        const values=rows.map(r=>({key:r.key,value:r.value??"",lastReadValue:r.lastReadValue,lastReadAt:r.lastReadAt,
            error:!!r.error,stale:!!r.stale,age:r.age||"",updated:r.updated||""}))
        lastReadings={source:rows,revision:revision,values:values}
        return values
    }
    function result(message){return {ok:true,message:message||"已完成"}}
    function denied(message){return {error:message}}
    function beginReceipt(owner,label){
        const ticket=++serial
        ++receiptVersion
        receipts[owner]=(receipts[owner]||[]).concat([{ticket:ticket,label:label,status:"等待应答",detail:"",time:new Date().toLocaleTimeString()}]).slice(-25)
        return {ticket:ticket,finish:error=>{
            ++receiptVersion
            const list=receipts[owner]
            if(list)receipts[owner]=list.map(r=>r.ticket===ticket?Object.assign({},r,{status:error?"失败":"成功",detail:error||"",time:new Date().toLocaleTimeString()}):r)
        }}
    }
    function resolveIssues(records){
        const issues={}
        for(const t of records){
            const issue=Templates.resolve(records,t.id).error
            if(issue)issues[t.id]=issue
        }
        return issues
    }
    function sameContent(a,b){
        if(a===b)return true
        if(!a||!b||typeof a!=="object"||typeof b!=="object"||Array.isArray(a)!==Array.isArray(b))return false
        const keys=Object.keys(a)
        return keys.length===Object.keys(b).length && keys.every(k=>Object.prototype.hasOwnProperty.call(b,k)&&sameContent(a[k],b[k]))
    }
    function monitorState(lines){
        if(!workspace.workflow)return null
        const flow=workspace.workflow, catalog=flow.catalog, now=Date.now(), views={}
        // Keep browser command availability tied to the same live workflow as the desktop.
        function commandHints(line, station) {
            const hints = {}
            for (const command of ["start", "stop", "reset"]) {
                const reason = station ? flow.stationDisabledReason(station, command)
                                       : flow.lineDisabledReason(line, command)
                if (reason) hints[command] = reason
                else if (station && !flow.canIssue(station, command)) hints[command] = "请检查工站设备与点位绑定"
            }
            return hints
        }
        for(const line of lines){
            const stations={},parameters={}
            const states=(line.stations||[]).map(s=>{
                const state=Observations.stationState(catalog,line,s,now)
                stations[s.id]={name:Observations.stationName(catalog,s),state:state,hint:Observations.stationHint(catalog,line,s,now),
                                mode:Observations.stationMode(catalog,line,s,now,state),
                                commandHints:commandHints(line,s)}
                return state
            })
            for(const p of line.params||[])parameters[p.id]=Observations.parameterReadback(catalog,line,p,now)
            const solos={}
            for(const s of line.solos||[])solos[s.id]={stale:Observations.soloStale(catalog,s,now)}
            const hasAlarm=flow.activeAlarms.some(a=>a.lineId===line.id)
            views[line.id]={state:Observations.lineState(catalog,line,now,states),
                commandHints:commandHints(line,null),
                badge:Observations.commandBadge(catalog,line,flow.holds,now,hasAlarm,states),
                guide:Observations.controlGuide(catalog,line),stations:stations,parameters:parameters,solos:solos}
        }
        return Object.assign({},flow.snapshot(),{overview:Observations.overview(catalog,lines,now),lines:views})
    }
    function dispatch(route,args){
        try{return handle(route,JSON.parse(JSON.stringify(args)))}catch(e){return denied(String(e.message||e))}
    }
    function handle(route,args){
        if(route==="release"){
            releaseRaw(args.owner)
            delete receipts[args.owner];return result()
        }
        if(!workspace.workspaceReady || workspace.stopping)return denied("工程正在加载")
        const snapshot=configuration(), doc=snapshot.document, rev=snapshot.revision, owner=args.owner
        if(route==="state"){
            const terminal=variables.remoteRawState()
            if(rawOwner===owner && (!terminal.active||terminal.token!==rawToken)){rawOwner="";rawToken=""}
            if(rawOwner===owner && args.watchRaw===terminal.key)rawLastSeen=Date.now()
            const raw=rawOwner && rawOwner===owner ? terminal : null
            const parts=[Qt.md5(epoch+"|"+owner),rev,String(deviceVersion),pointVersion+"-"+variables.readingRevision,
                String(logVersion),String(receiptVersion),String(mesVersion),raw?"1":"0"]
            const cursor=parts.join(".")
            const prior=String(args.cursor||"").split(".")
            const reuse=prior.length===parts.length && prior[0]===parts[0] && !raw
            if(reuse && cursor===args.cursor)return {unchanged:true}
            const changed=i=>!reuse || parts[i]!==prior[i]
            const state={revision:rev,cursor:cursor,partial:reuse,live:true,raw:raw}
            if(changed(1))Object.assign(state,{lineCatalog:snapshot.lineCatalog,config:doc,
                protocols:workspace.runtime?.supportedProtocols||[],protocolOptions:workspace.runtime?.protocolOptions||{},templateIssues:snapshot.templateIssues})
            if(changed(2))state.devices=workspace.devicesData.map(d=>({id:d.id,online:d.online,status:Status.labels[Status.code(d)],error:d.lastError||""}))
            if(changed(3))state.readings=readings()
            if(changed(4)){state.logs=workspace.copyLogs();state.logSequence=workspace.logSequence}
            if(changed(5))state.receipts=receipts[owner]||[]
            if(changed(6)||changed(1)||changed(2)||changed(3))state.mes=monitorState(doc.lines)
            return state
        }
        if(args.kind==="editLine"){
            if(args.live!==true || args.catalog!==snapshot.lineCatalog)return denied("设备或变量配置已变更，请重新核对绑定")
            const prior=args.base, replacement=args.record, id=replacement?.id||prior?.id
            if(!id || (prior && prior.id!==id))return denied("产线标识无效")
            const current=doc.lines.find(l=>l.id===id)||null
            if(!sameContent(current,prior||null))return denied("这条产线已被其他用户修改，请重新打开后核对")
            args.records=current?(replacement?doc.lines.map(l=>l.id===id?replacement:l):doc.lines.filter(l=>l.id!==id)):doc.lines.concat(replacement)
            args.kind="configure";args.section="lines"
        }else if(args.revision!==rev)return denied("工程配置已变更，请刷新并重新核对")
        const kind=args.kind, d=workspace.devicesData.findIndex(x=>x.id===args.id)
        if(kind==="templatePack")return {pack:Exchange.exportTemplates(doc.templates)}
        if(kind==="configPack"){
            if(args.section==="devices")return {pack:doc.devices.map(d=>Exchange.exportDevice(d,workspace.runtime.protocolOptions))}
            if(args.section==="variables")return {pack:doc.variables.map(Exchange.exportVariable)}
            return denied("不支持的分区")
        }
        if(kind==="inspectAddress")return workspace.runtime?.describeAddress(args.protocol,args.address)||{}
        if(kind==="deviceFormOptions")return {ports:workspace.runtime?.availableSerialPorts()||[],modes:workspace.runtime?.protocolTransports(args.protocol)||[],order:workspace.runtime?.defaultByteOrder(args.protocol)||"ABCD"}
        if(kind==="parseConfigPack"){
            if(args.section==="variables")return variables.previewImport(args.text,args.mode,args.route||"")
            if(args.section!=="devices")return denied("不支持的分区")
            const data=JSON.parse(args.text), records=Array.isArray(data)?data:data.devices
            if(!Array.isArray(records)||!records.length)return denied("设备列表为空")
            const merged=new Map(doc.devices.map(d=>[d.id,d]))
            for(const row of records){
                const d=row.RouteId||row.routeId?Exchange.device(Exchange.fields(row),workspace.runtime.protocolOptions):row
                if(!d.id||!d.name||!d.endpoint||!workspace.runtime.supportedProtocols.includes(d.protocol))return denied("设备配置无效")
                merged.set(d.id,d)
            }
            return {records:Array.from(merged.values()),added:records.length}
        }
        if(kind==="linePack")return {pack:Exchange.exportLines(doc.lines)}
        if(kind==="parseLinePack"){
            const incoming=Exchange.parseLinePack(args.text,doc.devices)
            const records=workspace.normalizeRemoteLines(incoming.map(l=>l.id?l:Object.assign({},l,{id:"line-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2)})))
            const merged=new Map(doc.lines.map(l=>[l.id,l]))
            for(const l of records)merged.set(l.id,l)
            return {records:Array.from(merged.values()),count:records.length}
        }
        if(kind==="parseTemplatePack"){
            const incoming=Exchange.parseTemplatePack(args.text), merged=new Map(Templates.normalize(doc.templates).map(t=>[t.id,t]))
            for(const t of incoming)merged.set(t.id,t)
            const records=Array.from(merged.values())
            for(const t of records){const cycle=Templates.resolve(records,t.id,true).error;if(cycle)return denied(cycle)}
            return {records:records,count:incoming.length,issues:resolveIssues(records)}
        }
        if(kind==="removeDevice"){
            if(d<0 || args.confirmed!==true)return denied("请确认待删除设备")
            const error=workspace.deleteDevice(d,args.removeVariables!==false)
            return error?denied(error):result("设备已删除")
        }
        if(kind==="clearLogs"){if(args.confirmed!==true)return denied("请确认清空日志");workspace.clearLogs();return result("日志缓冲已清空")}
        if(kind==="templatePreview" || kind==="templateApply")
            return variables.remoteTemplate(args.id,args.device,kind==="templatePreview"?undefined:args.slots)
        if(kind==="batchConnection"){
            if(args.confirmed!==true || !Array.isArray(args.ids))return denied("请确认设备范围")
            const wanted=new Set(args.ids),open=args.online===true
            const indexes=workspace.devicesData.map((record,i)=>wanted.has(record.id)&&Status.canConnect(record)===open?i:-1).filter(i=>i>=0)
            const error=workspace.connections(indexes,open)
            return error?denied(error):result("已处理 "+indexes.length+" 台设备")
        }
        if(kind==="connect"||kind==="disconnect"){
            if(d<0)return denied("设备已移除")
            const open=kind==="connect"
            const error=workspace.connection(d,open)
            return error?denied(error):result("连接操作已受理")
        }
        if(kind==="read"||kind==="write"){
            const row=variables.rowFor(args.id)
            if(!row || (kind==="write" && args.confirmed!==true))return denied("请确认变量及写入值")
            const receipt=beginReceipt(owner,row.name+" · "+(kind==="read"?"读取":"写入"))
            const ok=kind==="write"?variables.requestCommand(args.id,String(args.value),0,receipt.finish,{name:"浏览器操作"}):variables.remoteRead(args.id,receipt.finish)
            if(!ok){receipt.finish("设备离线、值无效或点位不允许此操作");return denied("设备离线、值无效或点位不允许此操作")}
            return result("请求已受理 · "+receipt.ticket)
        }
        if(kind==="rawStart"||kind==="rawSend"||kind==="rawStop"||kind==="rawClear"){
            const raw=variables.remoteRawState()
            if(kind==="rawStart"){
                if(raw.active && rawOwner!==owner)return denied("终端正在其他会话使用")
                if(!variables.remoteStartRaw(args.id))return denied("终端忙或设备离线")
                rawOwner=owner;rawToken=variables.remoteRawState().token;rawLastSeen=Date.now();return result("正在打开终端")
            }
            if(owner!==rawOwner || raw.key!==args.id || raw.token!==rawToken)return denied("终端不属于此会话")
            rawLastSeen=Date.now()
            if(kind==="rawSend"){
                if(args.confirmed!==true || !variables.remoteSendRaw(args.value,!!args.hex))return denied("终端未就绪或发送内容为空")
            } else if(kind==="rawClear")variables.remoteClearRaw()
            else releaseRaw(owner)
            return result()
        }
        if(kind==="configure" || kind==="removeTemplate"){
            if(kind==="removeTemplate" && (args.confirmed!==true || !doc.templates.some(t=>t.id===args.id)))return denied("请确认待删除模板")
            const section=kind==="removeTemplate"?"templates":args.section
            const records=kind==="removeTemplate"?Templates.removeTemplates(doc.templates,[args.id]):args.records
            if(!["devices","variables","lines","templates"].includes(section)||!Array.isArray(records))return denied("配置分区无效")
            if(section==="devices" && records.some(d=>!workspace.runtime.supportedProtocols.includes(d.protocol)))return denied("协议不受支持")
            if(section==="variables" && records.some(v=>!variables.acceptsRemoteRow(v)))return denied("有变量名称、地址、数据类型或权限无效")
            const next=Object.assign({},doc);next[section]=records
            const store=workspace.projectStore
            if(!store)return denied("工程存储不可用")
            const error=store.checkConfiguration(next)
            if(error)return denied(error)
            if(section==="templates"){
                const library=Templates.normalize(records)
                for(const t of library){const cycle=Templates.resolve(library,t.id,true).error;if(cycle)return denied(cycle)}
            }
            if(section==="lines"){
                const lines=workspace.normalizeRemoteLines(records)
                for(const line of lines){
                    const issue=Monitors.stationMonitorPlan(line).problem
                    if(issue)return denied(issue)
                }
                const error=workspace.saveLineRecords(lines)
                if(error)return denied(error)
                return result("产线配置已保存")
            }
            if(section==="devices"){
                if(records.some(r=>r.password||r.online!==undefined||r.state!==undefined))return denied("设备配置不可包含会话状态")
                const problem=workspace.updateDevices(records)
                if(problem)return denied(problem)
            }else if(section==="variables"){
                if(!variables.remoteConfigure(records))return denied(variables.store.saveError||"保存失败")
            }else{
                const problem=workspace.saveTemplates(records)
                if(problem)return denied(problem)
            }
            return result("配置已保存")
        }
        if(!workspace.workflow)return denied("产线监控尚未就绪")
        let error=""
        switch(kind){
        case "startPreview":
        case "resetPreview":{
            const flow=workspace.workflow, stationId=args.station||""
            const line=flow.lineBy(args.line), station=flow.stationBy(line,stationId)
            if(!line || (stationId && !station))return denied("产线或工站已移除")
            const command=kind==="resetPreview"?"reset":"start"
            error=command==="reset" ? flow.resetReview(args.line,stationId,args.alarmScope)
                : station ? flow.stationDisabledReason(station,command) : flow.lineDisabledReason(line,command)
            if(error)return denied(error)
            return {scope:flow.scopeName(line,station),
                    points:flow.describeTargets(flow.targets(args.line,stationId,command),command,stationId)}
        }
        case "command":{
            const receipt=beginReceipt(owner,"产线指令 · "+(workspace.workflow.labels[args.command]||""))
            error=workspace.workflow.execute(args.line,args.station||"",args.command,args.confirmed===true,args.alarmScope,"浏览器",
                group=>receipt.finish(group.success===group.total?"":group.details.join("；")))
            if(error){receipt.finish(error);return denied(error)}
            return Object.assign(result("已受理，请核对现场回执"),{ticket:receipt.ticket})
        }
        case "parameter":{
            const flow=workspace.workflow,line=flow.lineBy(args.line),param=line?.params?.find(p=>p.id===args.id)
            if(!param)return denied("参数不存在")
            const receipt=beginReceipt(owner,line.name+" · "+param.name)
            error=flow.parameter(args.line,args.id,args.value,args.confirmed===true,group=>
                receipt.finish(group.success===group.total?"":group.details.join("；")),"浏览器")
            if(error){receipt.finish(error);return denied(error)}
            return Object.assign(result("参数下发已受理，请核对各站回执"),{ticket:receipt.ticket})
        }
        case "ack":error=workspace.workflow.acknowledgeOccurrences(args.occurrences);break
        case "cancelHold":workspace.workflow.cancelHold(args.line);break
        default:return denied("未知操作")
        }
        return error?denied(error):result(kind==="command"?"已受理，请核对现场回执":"已完成")
    }
}
