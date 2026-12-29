import QtQml
import Workbench.Models
import Workbench.Domain
import "../Domain/DeviceStatus.js" as Status
import "../Domain/MesObservations.js" as Observations

// Shared by desktop and --serve. This object has no window, controls or page lifetime.
QtObject {
    id: session
    required property var runtime
    required property var projectStore
    property bool transientPreview:false
    property bool workspaceReady:false
    property bool readableProject:true
    property bool stopping:false
    property string saveProblem:""
    property var importedAlarmHistory:[]
    property string extensionExample:""
    property var devicesData:[]
    property var lineRecords:[]
    property var templateRecords:[]
    property var stagedImport:null
    signal notice(string message,string level,string source,int receiptSerial)
    signal reloaded()
    signal removed(int index)

    readonly property LineSchema lineSchema:LineSchema {}
    readonly property OperationHooks hooks:OperationHooks {workspace:session}
    readonly property LogBufferModel logs:LogBufferModel {}
    readonly property TaskJournal journal:TaskJournal {
        store:session.transientPreview?null:session.projectStore
    }
    readonly property int logSequence:logs.sequence
    readonly property VariableWorkspace variables:VariableWorkspace {
        hooks:session.hooks
        journal:session.journal
        devices:session.devicesData
        runtime:session.transientPreview?null:session.runtime
        templateRecords:session.templateRecords
        commitConfig:records=>session.commit({variables:records})
        onNotify:message=>session.showNotice(message)
        onLogged:(message,level)=>session.logOnly(message,level,"轮询")
    }
    readonly property MesWorkflow workflow:MesWorkflow {
        hooks:session.hooks
        activeWorkspace:session.workspaceReady && session.readableProject && !session.transientPreview && !session.stopping
        lines:session.lineRecords;devices:session.devicesData;rows:session.variables.variableRows
        readingRevision:session.variables.readingRevision;rowPositions:session.variables.rowPositions
        historySeed:session.importedAlarmHistory
        historyStore:session.transientPreview?null:session.projectStore
        onAlarmRaised:alarm=>{
            if (!alarm.variableKey)return
            const live=session.variables.live
            const channel=live.trendChannel(alarm.variableKey)
            if(channel && live.trends)live.trends.push(channel.wire,alarm.raisedAt,"",alarm.name,3)
        }
        function origin(actor,request){
            const source=actor && typeof actor==="object"?actor:{name:actor?"MES · "+actor:"MES 控制",actor:actor||""}
            return Object.assign({},source,{request})
        }
        onTrace:(source,request,message,failed)=>session.journal.record(origin(source,request),"MES 控制",message,failed)
        submitWrite:(key,value,pulseMs,receipt,actor)=>session.variables.requestCommand(
            key,value,pulseMs,receipt,origin(actor,receipt.request),true)
        requestConnection:id=>session.connection(session.devicesData.findIndex(d=>d.id===id),true)
        onNotify:(message,level,receiptSerial)=>session.showNotice(message,level,"MES 控制",receiptSerial)
    }
    readonly property RemoteBridge bridge:RemoteBridge {workspace:session;variables:session.variables}
    readonly property string liveVersion:bridge.pointVersion+"-"+variables.readingRevision
    function remoteRequest(action,args){return bridge.dispatch(action,args)}
    function normalizeRemoteLines(lines){return lineSchema.migrateLines(lines,devicesData,variables.variableRows)}
    function copyLogs(){return logs.copyEntries()}
    function clearLogs(){logs.clear()}
    function logOnly(message,level,source) {
        logs.record(message,level||"INF",source||"现场工程")
        if(projectStore && !transientPreview)projectStore.appendLog(level||"INF",source||"现场工程",message)
    }
    function showNotice(message,level,source,receiptSerial) {
        logOnly(message,level,source)
        notice(message,level||"INF",source||"",receiptSerial||0)
    }
    function transitionProblem() {
        return variables.live.transitionProblem() || hooks.bridge?.runtime.configurationProblem() ||
               (workflow.pendingGroups || hooks.activeCount?"现场操作尚未完成，请等待回执":"")
    }
    function beginShutdown(){
        variables.live.stopping=true
        stopping=true
        journal.flush()
    }
    function deviceConfig(d) {return Status.configuration(d)}
    function document() {
        const data={format:"CommunicationWorkbench",version:1,devices:devicesData.map(deviceConfig),
                variables:variables.exportConfig(),lines:session.lineRecords,templates:session.templateRecords}
        if(importedAlarmHistory.length)data.importedAlarmHistory=importedAlarmHistory
        if(extensionExample)data.extensionExample=extensionExample
        if(hooks.guards.length)data.operationHooks=hooks.guards
        return data
    }
    // A rejected edit must never change a connection, a polling plan or a published model.
    function commit(changes) {
        if(transientPreview)return ""
        if(stopping || !workspaceReady)return "工程正在切换或关闭"
        if(changes.lines || changes.devices || changes.variables || changes.templates){
            const problem=hooks.bridge?.runtime.configurationProblem()
            if(problem)return problem
        }
        const next=Object.assign({},document(),changes)
        const error=readableProject ? projectStore.save(next) : "原工程无法读取，请先导出当前配置"
        saveProblem=error
        journal.record(null,"配置",Object.keys(changes).join("、")+(error?" · "+error:" · 已保存"),!!error)
        if(error)showNotice(error,"ERR","工程文件")
        return error
    }
    function saveLineRecords(records){
        const error=commit({lines:records})
        if(!error)lineRecords=records
        return error
    }
    function saveTemplates(records){
        const error=commit({templates:records})
        if(!error)templateRecords=records
        return error
    }
    function disconnectAll(){
        if(runtime)devicesData.forEach(d=>runtime.disconnectDevice(d.id))
    }
    function applyDocument(data) {
        workflow.resetSession()
        data=JSON.parse(JSON.stringify(data))
        importedAlarmHistory=data.importedAlarmHistory||[]
        hooks.guards=data.operationHooks||[]
        extensionExample=["BarcodeToPlc","CameraScan","WidthControl"].includes(data.extensionExample)?data.extensionExample:""
        devicesData=data.devices.map(d=>Object.assign(deviceConfig(d),{online:false,state:"未连接"}))
        variables.loadConfig(data.variables)
        lineRecords=normalizeRemoteLines(data.lines)
        templateRecords=data.templates
        logs.reset([])
        reloaded()
    }
    function connectSavedDevices() {
        for(const d of devicesData)if(d.autoConnect!==false && Status.canConnect(d))runtime.connectDevice(d.id,deviceConfig(d))
    }

    function routeProblem(id){
        return variables.live.transitionProblem(id)
    }
    function updateDevices(records) {
        const close=[], reconnect=[]
        const oldById=new Map(devicesData.map(d=>[d.id,d]))
        const next=records.map(record=>{
            const d=deviceConfig(record), old=oldById.get(d.id)
            oldById.delete(d.id)
            if(old && (old.autoConnect!==false)===(d.autoConnect!==false) &&
                ["endpoint","protocol","transport","order","station","rack","slot","timeoutMs","minIoIntervalMs","readGapRegisters","bitWriteMode","autoReconnect","reconnectMs"].every(k=>old[k]===d[k]))
                return Object.assign(d,{online:old.online,state:old.state,lastError:old.lastError||""})
            if(old)close.push(old.id)
            if(d.autoConnect!==false)reconnect.push(d)
            return Object.assign(d,{online:false,state:"未连接"})
        })
        for(const id of oldById.keys())close.push(id)
        for(const id of close){const error=routeProblem(id);if(error)return error}
        const error=commit({devices:next.map(deviceConfig)})
        if(error)return error
        for(const id of close){
            if(runtime && !transientPreview)runtime.disconnectDevice(id)
            variables.live.linkState(id,"offline")
        }
        devicesData=next
        if(!transientPreview && runtime)for(const d of reconnect)runtime.connectDevice(d.id,deviceConfig(d))
        return ""
    }
    function connection(index,open) {return connections([index],open)}
    function connections(indexes,open) {
        if(!runtime || transientPreview || stopping)return "运行环境不可用"
        const selected=new Set(indexes)
        for(const i of selected){
            const d=devicesData[i]
            if(!d)return "设备已移除"
            const problem=routeProblem(d.id)
            if(problem){showNotice(problem,"WRN","通讯");return problem}
        }
        if(indexes.some(i=>open!==(devicesData[i].autoConnect!==false))){
            const next=devicesData.map((d,i)=>selected.has(i)?Object.assign({},d,{autoConnect:open}):d)
            const error=commit({devices:next.map(deviceConfig)})
            if(error)return error
            devicesData=next
        }
        for(const i of selected){
            const d=devicesData[i]
            journal.record(null,"通讯",d.name+(open?" · 请求连接":" · 请求断开"),false,"","",{device:d.name,result:"已请求"})
            if(open){if(Status.canConnect(d))runtime.connectDevice(d.id,deviceConfig(d))}
            else runtime.disconnectDevice(d.id)
        }
        return ""
    }
    function removalSnapshot(index) {
        const d=devicesData[index]
        if(!d)return null
        const points=variables.store.scopeRows(index).map(r=>variables.store.configOf(r))
        return {name:d.name,count:points.length,signature:JSON.stringify([Status.configKey(d),points])}
    }
    function deleteDevice(index,removeVariables=true,prior=null) {
        if(index<0 || !devicesData[index])return "设备已移除"
        if(prior && removalSnapshot(index).signature!==prior.signature)return "设备或变量已变更，请重新核对后删除"
        const id=devicesData[index].id, problem=routeProblem(id)
        if(problem)return problem
        const next=devicesData.filter((_,i)=>i!==index)
        const configs=variables.exportConfig().filter(r=>!removeVariables || r.deviceId!==id)
        for(const cfg of configs)if(cfg.deviceId===id)cfg.orphan=true
        const error=commit({devices:next.map(deviceConfig),variables:configs})
        if(error)return error
        if(runtime && !transientPreview)runtime.disconnectDevice(id)
        variables.live.linkState(id,"offline")
        const store=variables.store
        const remaining=store.rows.filter(r=>!removeVariables || r.deviceId!==id).map(r=>
            r.deviceId===id?Object.assign({},r,store.emptyReading(),{device:-2,orphan:true}):r)
        store.replaceRows(remaining)
        devicesData=next
        variables.live.invalidate()
        removed(index)
        return ""
    }
    function importDocument() {
        if(!stagedImport)return
        const busy=transitionProblem()
        if(busy){showNotice(busy,"WRN","工程导入");return}
        const data=JSON.parse(JSON.stringify(stagedImport))
        try {
            data.lines=lineSchema.migrateLines(data.lines,data.devices,data.variables)
            const history=Observations.mergeHistory(importedAlarmHistory,data.importedAlarmHistory||[])
            if(history.length)data.importedAlarmHistory=history
        } catch(error) {
            showNotice("导入失败 · "+error.message,"ERR","工程导入");return
        }
        const error=projectStore.save(data,true)
        if(error){showNotice(error,"ERR","工程导入");return}
        workspaceReady=false;disconnectAll()
        readableProject=true;saveProblem=""
        applyDocument(data);stagedImport=null;workspaceReady=true
        if(!transientPreview)connectSavedDevices()
        showNotice("已导入现场工程，并按设备配置连接")
    }
    function openProject(){
        journal.load()
        if (projectStore) {
            const loaded = projectStore.load()
            readableProject = !loaded.error
            applyDocument(loaded.project || {devices:[], variables:[], lines:[], templates:[]})
            if (loaded.error) {
                saveProblem = loaded.error
                showNotice("读取现场工程失败 · " + loaded.error, "ERR", "工程文件")
            } else if (loaded.missing && !transientPreview) {
                saveProblem = projectStore.save(document())
                if (saveProblem) showNotice("创建现场工程失败 · " + saveProblem, "ERR", "工程文件")
            }
        }
        workspaceReady=true
        if (runtime && readableProject && !transientPreview) connectSavedDevices()
    }
    readonly property Connections events:Connections {
        target:session.runtime
        function onDeviceStateChanged(id,state,message) {
            if(!session.workspaceReady) return
            const idx=session.devicesData.findIndex(d=>d.id===id)
            if(idx<0)return
            const record=session.devicesData[idx]
            const previous=Status.code(record)
            // Automatic retries flip between 重连中 and 连接中; only the first drop and the recovery are announced.
            const retrying=previous==="reconnecting" && (state==="connecting" || state==="reconnecting")
            const next=retrying?"reconnecting":state
            const detail=message || (retrying?record.lastError:"") || ""
            if(previous===next && (record.lastError||"")===detail)return
            session.devicesData=session.devicesData.map((d,i)=>i===idx?Object.assign({},d,{online:next==="online",state:next,lastError:detail}):d)
            if(!retrying)session.showNotice(record.name+" · "+Status.labels[next]+(message?" · "+message:""),state==="error"||state==="reconnecting"?"ERR":"INF","通讯")
        }
    }
}
