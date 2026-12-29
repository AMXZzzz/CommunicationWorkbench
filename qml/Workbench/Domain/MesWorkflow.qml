import QtQml
import Workbench.Models
import "BindingCatalog.js" as Bindings
import "MesObservations.js" as Observations
import "MonitorValues.js" as Values

QtObject {
    id: flow
    property bool activeWorkspace: false
    property var devices: []
    property var lines: []
    property var rows: []
    property int readingRevision: 0
    property var rowPositions: null
    property var historyStore: null
    property var historySeed: []
    property var submitWrite: null
    property var hooks: null
    property var requestConnection: null
    signal trace(var source,string request,string message,bool failed)
    signal alarmRaised(var alarm)
    signal alarmEnded(var alarm)
    // Only dispatch results carry a serial. Holds and alarms remain independent notices.
    signal notify(string message,string level,int receiptSerial)
    readonly property var catalog: Bindings.create(devices,rows,rowPositions)
    property var activeAlarms: []
    property var history: []
    property var holds: []
    property var downtime: ({})
    property var lastOutcome: ({})
    property int sequence: 0
    property int generation: 0
    property var initialConnections: []
    readonly property StationCommands commands: StationCommands {}
    property bool loaded: false
    property bool historyDirty: false
    property var pendingLines: []
    property var parameterTasks: []
    readonly property int pendingGroups: pendingLines.length
    function parameterBusy(lineId,paramId){
        return pendingLines.includes(lineId) || parameterTasks.some(t=>t.line===lineId && t.param===paramId)
    }
    property string historyError: ""
    property double historyRetryAt:0
    readonly property var labels: ({start:"启动",stop:"停止",reset:"复位"})
    readonly property Timer serviceTimer:Timer {interval:250;repeat:true;running:flow.activeWorkspace;onTriggered:flow.service(Date.now())}
    readonly property Timer observationTimer:Timer {id:observer;interval:0;onTriggered:if(flow.activeWorkspace)flow.observe(Date.now())}
    onRowsChanged:observer.restart()
    onReadingRevisionChanged:observer.restart()
    onDevicesChanged:observer.restart()
    onLinesChanged:observer.restart()
    onActiveWorkspaceChanged:{if(!activeWorkspace)resetSession();else observer.restart()}

    function snapshot(){return {activeAlarms:activeAlarms,history:history,holds:holds,downtime:downtime,lastOutcome:lastOutcome,
        pendingGroups:pendingGroups,pendingLines:pendingLines,parameterTasks:parameterTasks.map(t=>({line:t.line,param:t.param}))}}
    function saveHistory(){
        if(!historyDirty || !historyStore)return
        const error=historyStore.saveAlarmHistory(history)
        if(error && historyError!==error)notify("报警记录保存失败 · "+error,"ERR",0)
        historyError=error||"";historyDirty=!!error
        if(error)historyRetryAt=Date.now()+5000
    }
    function resetSession(){
        for(const id of new Set(activeAlarms.map(a=>a.extension).filter(Boolean)))clearExtensionAlarms(id,"现场工程关闭")
        saveHistory();generation++;initialConnections=[];commands.clear()
        holds=[];downtime={};activeAlarms=[];history=[];lastOutcome={};pendingLines=[];parameterTasks=[];loaded=false;historyDirty=false;historyError=""
    }
    function lineBy(id){return lines.find(l=>l.id===id)}
    function stationBy(line,id){return line?.stations?.find(s=>s.id===id)}
    function authorized(t){
        return t.actor?.active!==false && (!t.actor?.valid || t.actor.valid()) && (!t.authorized || t.authorized())
    }
    function revokeExpired(){
        const owned=h=>!authorized(h)
        const removed=holds.filter(owned)
        for(const h of removed)commands.cancel(h.identity)
        if(removed.length)holds=holds.filter(h=>!removed.includes(h))
        const cancelled=initialConnections.filter(w=>owned(w.target))
        initialConnections=initialConnections.filter(w=>!cancelled.includes(w))
        for(const w of cancelled)w.done("授权已失效，未下发")
        for(const h of removed)trace(h.actor,h.request,h.name+" · 授权已失效，已撤销保持",true)
    }
    function observe(now){
        if(!activeWorkspace)return
        if(!loaded){history=Observations.mergeHistory(historyStore?Array.from(historyStore.loadAlarmHistory()||[]):[],historySeed);loaded=true}
        const rules=activeAlarms.filter(a=>!a.extension)
        const observations=Observations.observations(catalog,lines,rules,now)
        const next=observations.active.concat(activeAlarms.filter(a=>a.extension))
        if(JSON.stringify(next)!==JSON.stringify(activeAlarms)){
            const prior=new Set(rules.map(Observations.occurrenceId))
            activeAlarms=next
            for(const a of observations.active)if(!prior.has(Observations.occurrenceId(a)))alarmRaised(a)
        }
        recordEnded(observations.ended.reverse())
        const clocks=Object.create(null)
        for(const l of lines)clocks[l.id]=Observations.clock(downtime[l.id],Observations.lineState(catalog,l,now),now)
        downtime=clocks
        revokeExpired()
        const retained=holds.filter(h=>{
            const line=lineBy(h.lineId),station=stationBy(line,h.stationId)
            if(!station || !sameTarget(h))return false
            if(h.command==="start" && Observations.stationState(catalog,line,station,now)==="alarm"){
                notify(line.name+" · "+Observations.stationName(catalog,station)+" 报警，已退出启动保持","WRN",0);return false
            }
            return true
        })
        if(retained.length!==holds.length){for(const h of holds)if(!retained.includes(h))commands.cancel(h.identity);holds=retained}
    }
    function recordEnded(records) {
        if(!records.length)return
        history=Observations.mergeHistory(records,history)
        historyDirty=true
        saveHistory()
        for(const alarm of records)alarmEnded(alarm)
    }
    function raiseExtensionAlarm(project,b) {
        const key=JSON.stringify(["extension",project,b.lineId,b.stationId,b.name])
        const existing=activeAlarms.find(a=>a.key===key)
        if(existing)return existing
        const l=lineBy(b.lineId),s=stationBy(l,b.stationId)
        const owner=s?.deviceId||l?.masterDeviceId||""
        const prior=history.find(a=>a.key===key)
        const alarm={key,extension:project,source:"扩展 · "+project,lineId:b.lineId,lineName:l?.name||"扩展报警",
            stationId:b.stationId,stationName:Observations.stationName(catalog,s)||project,
            name:b.name,code:b.code,severity:b.severity,advice:b.advice,deviceId:owner,
            device:catalog.byDevice[owner]?.name||"",endpoint:"",address:"",variable:project,
            value:"",condition:"扩展上报",raisedAt:Math.max(Date.now(),(prior?.raisedAt||0)+1),ackedAt:0,waiting:false}
        activeAlarms=activeAlarms.concat([alarm])
        alarmRaised(alarm)
        return alarm
    }
    function clearExtensionAlarms(project,reason,scope) {
        const now=Date.now(),ended=[]
        const remaining=activeAlarms.filter(a=>{
            if(a.extension!==project || (scope && (a.lineId!==scope.lineId || a.stationId!==scope.stationId || a.name!==scope.name)))return true
            ended.push(Object.assign({},a,{endedAt:Math.max(now,a.raisedAt),reason}))
            return false
        })
        if(!ended.length)return false
        activeAlarms=remaining
        recordEnded(ended)
        return true
    }
    function releaseExtension(actor){
        actor.active=false
        const owned=t=>t.actor===actor || t.actor?.parent===actor
        for(const h of holds)if(owned(h))commands.cancel(h.identity)
        holds=holds.filter(h=>!owned(h))
        const removed=initialConnections.filter(w=>owned(w.target))
        initialConnections=initialConnections.filter(w=>!owned(w.target))
        for(const w of removed)w.done("扩展已停止")
        clearExtensionAlarms(actor.id,"扩展已停止")
    }
    function acknowledge(key,raisedAt){
        if(!activeWorkspace)return "产线监控未就绪"
        const displayed=activeAlarms.filter(a=>!key || a.key===key && (raisedAt===undefined || raisedAt===a.raisedAt))
        return acknowledgeOccurrences(displayed.map(Observations.occurrenceId))
    }
    function acknowledgeOccurrences(ids){
        if(!activeWorkspace || !Array.isArray(ids))return "请刷新报警记录"
        const targets=new Set(ids)
        observe(Date.now())
        if(!targets.size || activeAlarms.filter(a=>targets.has(Observations.occurrenceId(a))).length!==targets.size)
            return "报警已变化，请刷新后重新确认"
        activeAlarms=activeAlarms.map(a=>targets.has(Observations.occurrenceId(a))&&!a.ackedAt?Object.assign({},a,{ackedAt:Date.now()}):a)
        return ""
    }
    function cancelHold(lineId,stationId){
        const removed=holds.filter(h=>h.lineId===lineId && (!stationId || h.stationId===stationId))
        for(const h of removed){
            commands.cancel(h.identity)
            trace(h.actor,h.request,h.name+" · 已撤销保持",false)
        }
        holds=holds.filter(h=>!removed.includes(h))
        if(removed.length)notify((lineBy(lineId)?.name||lineId)+" · 已撤销保持","INF",0)
    }
    function signature(device,row){return Bindings.signalSignature(device,row)}
    function stationIdentity(lineId,stationId){return JSON.stringify([lineId,stationId])}
    function target(line,station,command,value,param) {
        const owner=station?station.deviceId:line.masterDeviceId
        const key=param?(station?station.paramBindings?.[param.id]:param.variableKey):station.bindings?.[command]
        const row=Bindings.point(catalog,key,owner,"write"),dev=catalog.byDevice[owner]
        const config=param?null:station.commands?.[command]
        const stateKey=station?.bindings?.state
        return {lineId:line.id,stationId:station?.id||"",identity:stationIdentity(line.id,station?.id||""),name:Observations.stationName(catalog,station)||"线主控",
            owner:owner,key:key||"",wire:signature(dev,row),command:command,paramId:param?.id||"",value:param?String(value):String(config?.value??"1"),
            pulseMs:config?.mode==="pulse"?Math.max(1,Number(config.pulseMs)||300):0,
            stateWire:param?"":signature(dev,Bindings.point(catalog,stateKey,owner,"read")),
            mapping:param?"":JSON.stringify(station.useLineMapping===false?station.mapping:line.mapping)}
    }
    function currentTarget(t){
        const l=lineBy(t.lineId),s=stationBy(l,t.stationId)
        if(!l || (t.stationId && !s))return null
        const p=t.paramId?l.params?.find(x=>x.id===t.paramId):null
        if(t.paramId && !p)return null
        return target(l,s,t.command,t.value,p)
    }
    function sameTarget(t){
        const c=currentTarget(t)
        return c && c.wire===t.wire && c.wire!=="" && c.value===t.value && c.pulseMs===t.pulseMs && c.stateWire===t.stateWire && c.mapping===t.mapping
    }
    function targets(lineId,stationId,command,value,paramId){
        const l=lineBy(lineId)
        if(!l)return []
        if(paramId){
            const p=l.params?.find(x=>x.id===paramId)
            if(!p)return []
            const result=(l.stations||[]).map(s=>target(l,s,"",value,p))
            if(p.variableKey)result.unshift(target(l,null,"",value,p))
            return result
        }
        // Empty means this station does not participate. Keep broken references visible in the result.
        return (l.stations||[]).filter(s=>(!stationId || stationId===s.id) && s.bindings?.[command]).map(s=>target(l,s,command))
    }
    function canIssue(station,command) {
        const device=catalog.byDevice[station.deviceId]
        return activeWorkspace && !!device && (device.online || !!requestConnection)
            && !!Bindings.point(catalog,station.bindings?.[command],station.deviceId,"write")
    }
    // Explicit HMI disabled-state explanations: every disabled command button tells the operator why.
    function stationDisabledReason(station, command) {
        if (!activeWorkspace) return "请先进入现场工程"
        if (command !== "stop" && pendingGroups > 0) return "上一条指令正在下发中，请稍候"
        if (!station?.deviceId) return "该工站未绑定设备，请在产线配置选择设备"
        const device = catalog.byDevice[station.deviceId]
        if (!device) return "绑定的设备已被删除，请在产线配置重新绑定"
        const key = station.bindings?.[command]
        const verb = labels[command] || command
        if (!key) return "该工站不参与「" + verb + "」"
        if (!device.online && !requestConnection) return "设备离线，请先在设备管理连接「" + device.name + "」"
        const row = Bindings.rowFor(catalog, key)
        if (!row || Bindings.deviceOf(row,catalog.devices)!==station.deviceId) return "绑定的「" + verb + "」变量已失效，请在产线配置重选"
        if (!Bindings.permits(row, "write")) return "「" + row.name + "」为只读变量，无法下发" + verb
        return ""
    }
    function lineDisabledReason(line, command) {
        if (!activeWorkspace) return "请先进入现场工程"
        if (command !== "stop" && pendingGroups > 0) return "上一批指令正在执行中，请稍候"
        if (!line?.stations?.length) return "当前产线尚未添加工站"
        const list = line.stations.filter(s=>s.bindings?.[command])
        const verb = labels[command] || command
        if (!list.length) return "未绑定「" + verb + "」点位，请在产线配置中为参与的工站选择可写变量"
        if (command==="reset" && pendingReset(line.id,"")) return "请先确认该产线的全部报警"
        if (list.some(s => canIssue(s, command))) return ""
        const anyBound = list.some(s => !!Bindings.point(catalog, s.bindings?.[command], s.deviceId, "write"))
        if (!anyBound) return "已绑定的「" + verb + "」点位不可写或已失效，请检查产线配置"
        return "参与「" + verb + "」的工站设备离线，请先在设备管理连接设备"
    }
    function pendingReset(lineId,stationId){
        return activeAlarms.some(a=>a.lineId===lineId && (!stationId || !a.stationId || a.stationId===stationId) && !a.ackedAt)
    }
    function resetBlockReason(lineId,stationId){
        if(pendingReset(lineId,stationId))return stationId?"请先确认本工站及整线报警":"请先确认该产线的全部报警"
        if(pendingGroups)return "等待当前指令应答"
        if(!targets(lineId,stationId,"reset").some(t=>t.wire))return "未绑定可写的复位点位"
        return ""
    }
    function resetReview(lineId,stationId,alarmScope){
        observe(Date.now())
        if(alarmScope){
            const matches=alarmScope.occurrence
                ? activeAlarms.some(a=>a.lineId===lineId && a.stationId===stationId && Observations.occurrenceId(a)===alarmScope.occurrence)
                : !stationId && activeAlarms.length && activeAlarms.every(a=>a.lineId===lineId)
            if(!matches)return "报警范围已改变，请重新核对"
        }
        return resetBlockReason(lineId,stationId)
    }
    function targetDescription(t){
        if(!t.wire)return t.name+(t.key?" · 变量不可写或绑定已失效":" · 跳过（未绑定可写点位）")
        const point=Bindings.rowFor(catalog,t.key)
        const connect=!catalog.byDevice[t.owner]?.online && requestConnection ? "（先连接设备）" : ""
        return t.name+connect+" · "+point.name+" ["+point.address+"]  写入 "+t.value+(t.pulseMs?"，"+t.pulseMs+" ms 后回零":"")
    }
    function describeTargets(list,command,stationId){
        const lines=list.map(t=>targetDescription(t))
        if(command==="start"){
            if(!stationId)lines.push("整线仅下发一次，各工站按各自的写入方式执行。")
            else if(list.some(t=>t.wire && t.stateWire))lines.push("每 5 秒核对工站状态，偏离目标时重新下发。可撤销保持。")
        }
        return lines
    }
    function scopeName(line,station){
        return station ? line.name+" / "+Observations.stationName(catalog,station) : line.name+" · 整线"
    }
    function intercept(lineId,stationId,command,param,value,list,confirmed,alarmScope,actor,onComplete){
        const line=lineBy(lineId), station=stationBy(line,stationId)
        const action=param?"参数下发":(stationId?"工站":"整线")+labels[command]
        const version=generation, fingerprint=JSON.stringify(list)
        const item=t=>({StationId:t.stationId,Name:t.name,DeviceId:t.owner||t.deviceId||"",
            VariableId:t.key||t.variableId,Value:String(t.value),Error:t.error||""})
        const ctx={Action:action,Name:param?.name||station?.name||line.name,Source:actor?.name||actor||"本机",
            LineId:lineId,StationId:stationId||"",ParameterId:param?.id||"",DeviceId:station?.deviceId||"",
            Value:value||"",Targets:list.filter(t=>t.key).map(item)}
        const valid=()=>{
            if(version!==generation || !activeWorkspace || actor?.active===false || actor?.valid && !actor.valid())return "原操作已失效"
            if(JSON.stringify(targets(lineId,stationId,command,value,param?.id))!==fingerprint)return "目标配置已改变，请重新核对"
            if(command==="reset" && pendingReset(lineId,stationId))return "请先确认报警"
            return ""
        }
        let actual=null
        const original=(op,reply)=>{
            if(param && value!==ctx.Value && lineBy(lineId)?.stations?.some(s=>
                Observations.stationState(catalog,lineBy(lineId),s,Date.now())==="run"))
                return reply(hooks.failure("运行中下发值已被 Hook 修改，请核对新值后重新确认",true))
            const done=(group,items)=>{
                actual={group,items}
                const success=group.success===group.total
                reply({Success:success,Error:success?"":group.details.join("；"),Items:items.map(item)})
            }
            const error=param?parameter(lineId,param.id,ctx.Value,confirmed,done,actor,op)
                :execute(lineId,stationId,command,confirmed,alarmScope,actor,done,op)
            if(error)reply(hooks.failure(error,true))
        }
        return hooks.dispatch(ctx,original,result=>{
            if(actual){
                const g=actual.group
                if(param){
                    if(!result.Success && g.total===g.success){
                        g.postError="写入已确认，后续操作失败 · "+result.Error
                        g.details.push(g.postError)
                        notify(line.name+" · "+g.postError,"ERR",g.serial)
                    }
                    if(g.serial===lastOutcome.serial)lastOutcome=Object.assign({},lastOutcome,{
                        checking:false,postError:g.postError||"",firstError:g.postError||lastOutcome.firstError,
                        details:g.details.slice()})
                }
                onComplete?.(g,actual.items)
                return
            }
            const text=result.Success?"由扩展执行完成":result.Error||"操作被拒绝"
            const group={serial:++sequence,title:ctx.Name+" · "+action,total:1,complete:1,
                success:result.Success?1:0,details:[text],replaced:!!result.Replaced,cancelled:!!result.Cancelled}
            const caption=param?group.title+" · "+line.name:scopeName(line,station)+" · "+labels[command]
            lastOutcome=Object.assign({},group,{caption,firstError:result.Success?"":text})
            notify(group.title+" · "+text,result.Success?"INF":"WRN",group.serial)
            onComplete?.(group,[])
        },valid)
    }
    function execute(lineId,stationId,command,confirmed,alarmScope,actor,onComplete,permit){
        if(!activeWorkspace || !Object.hasOwnProperty.call(labels,command))return "现场工程或指令无效"
        if(command!=="stop" && !confirmed)return "请确认现场下发"
        if(command==="reset"){
            const reason=resetReview(lineId,stationId,alarmScope)
            if(reason)return reason
        } else observe(Date.now())
        const list=targets(lineId,stationId,command)
        if(!list.length)return "没有可下发的工站"
        if(!permit && hooks && intercept(lineId,stationId,command,null,"",list,confirmed,alarmScope,actor,onComplete))return ""
        if(command==="stop" && hooks)hooks.cancelStarts(lineId,stationId)
        // Supersede pending commands across the original scope even for start-only stations on a line stop.
        const serial=++sequence
        const scope=(lineBy(lineId).stations||[]).filter(s=>!stationId || s.id===stationId)
        for(const s of scope)commands.cancel(stationIdentity(lineId,s.id))
        const request=actor?.request||commands.newRequest()
        const next=holds.filter(h=>h.lineId!==lineId || (stationId && h.stationId!==stationId))
        for(const t of list){
            t.actor=actor;t.request=request;t.intent=serial;t.authorized=permit?.valid;commands.begin(t.identity,serial,false)
            // Line commands are one-shot. Only an individual station can request state-based retries.
            if(!stationId || command==="reset" || !t.wire || !t.stateWire)continue
            const l=lineBy(lineId),state=Observations.stationState(catalog,l,stationBy(l,t.stationId),Date.now())
            if(command==="start" && state==="alarm")continue
            commands.begin(t.identity,serial,true)
            next.push(Object.assign({},t,{since:Date.now(),round:0,awaitingFirst:true}))
        }
        holds=next
        const line=lineBy(lineId)
        runGroup(list,line.name+" · "+labels[command],serial,onComplete,
                 scopeName(line,stationBy(line,stationId))+" · "+labels[command])
        return ""
    }
    function parameter(lineId,paramId,value,confirmed,onComplete,actor,permit){
        value=String(value??"").trim()
        if(!activeWorkspace || !value)return "请填写参数值"
        if(!confirmed && lineBy(lineId)?.stations?.some(s=>Observations.stationState(catalog,lineBy(lineId),s,Date.now())==="run"))return "请确认向运行中的产线下发参数"
        const p=lineBy(lineId)?.params?.find(x=>x.id===paramId)
        if(!p)return "参数不存在"
        const list=targets(lineId,"","",value,paramId)
        if(!list.some(t=>t.wire))return "没有为此参数绑定可写变量"
        if(!permit && hooks && intercept(lineId,"","",p,value,list,confirmed,null,actor,onComplete))return ""
        const request=actor?.request||commands.newRequest()
        for(const t of list){t.actor=actor;t.request=request;t.authorized=permit?.valid}
        const title=p.name+" = "+value
        runGroup(list.filter(t=>t.key),title,++sequence,onComplete,
                 title+(p.unit?" "+p.unit:"")+" · "+lineBy(lineId).name,!!permit)
        return ""
    }
    function runGroup(list,title,serial,onComplete,caption,forwarded=false){
        const group={request:list[0]?.request||"",serial:serial,title:title,total:list.length,complete:0,success:0,details:[],generation:generation}
        let firstError=""
        const outcomeSnapshot=()=>Object.assign({},group,{caption,firstError,details:group.details.slice(),
            checking:forwarded && group.complete===group.total && group.success===group.total})
        const lineId=list[0].lineId
        pendingLines=pendingLines.concat([lineId])
        lastOutcome=outcomeSnapshot()
        if(list.length)trace(list[0].actor,group.request,title+" · 受理 "+list.length+" 项",false)
        const items=[]
        for(const [index,t] of list.entries()){
            const done=error=>{
                if(group.generation!==generation)return
                if(t.intent){
                    const armed=commands.finish(t.identity,t.intent,false,!error,Date.now())
                    const index=holds.findIndex(h=>h.identity===t.identity && h.intent===t.intent)
                    if(index>=0)holds=armed ? holds.map((h,i)=>i===index?Object.assign({},h,{awaitingFirst:false}):h)
                                             : holds.filter((_,i)=>i!==index)
                }
                group.complete++;if(!error)group.success++
                if(error)trace(t.actor,t.request,t.name+" · "+error,true)
                if(onComplete)items[index]={stationId:t.stationId,name:t.name,deviceId:t.owner,variableId:t.key,value:t.value,error:error||""}
                const detail=t.name+" · "+(error||"已确认")
                group.details.push(detail)
                if(error && !firstError)firstError=detail
                if(group.serial===lastOutcome.serial)lastOutcome=outcomeSnapshot()
                if(group.complete===group.total){
                    const pending=pendingLines.slice()
                    pending.splice(pending.indexOf(lineId),1)
                    pendingLines=pending
                    notify(title+" · "+group.success+"/"+group.total+" 已确认，"+group.details.join("；"),group.success===group.total?"INF":"WRN",group.serial)
                    if(onComplete)onComplete(group,items)
                }
            }
            if(!t.wire){done(t.key?"变量不可写或绑定已失效":"未绑定点位");continue}
            if(catalog.byDevice[t.owner]?.online){send(t,done,false);continue}
            if(!requestConnection){done("设备离线");continue}
            const requested=initialConnections.some(wait=>wait.target.owner===t.owner)
            const waitMs=Math.max(1000,Number(catalog.byDevice[t.owner]?.timeoutMs)||2000)+500
            t.expiresAt=commands.tick()+waitMs
            initialConnections.push({target:t,done:done,until:Date.now()+waitMs})
            if(!requested)requestConnection(t.owner)
        }
    }
    function send(t,done,repeating){
        const version=generation
        const valid=()=>activeWorkspace && (!t.expiresAt || commands.tick()<t.expiresAt) && authorized(t) && generation===version && sameTarget(t) && (!t.intent || commands.current(t.identity,t.intent))
            && (!repeating || holds.some(h=>h.identity===t.identity && h.intent===t.intent) && retryDue(t,Date.now()))
            && (t.command!=="reset" || !pendingReset(t.lineId,t.stationId))
        if(!valid()){done("指令已撤销或配置已改变");return}
        let settled=false
        const receipt=error=>{
            if(settled)return
            settled=true
            done(error||"")
        }
        receipt.valid=valid
        receipt.request=t.request
        receipt.round=t.round||0
        if(!submitWrite || !submitWrite(t.key,t.value,t.pulseMs,receipt,t.actor))receipt("写入未受理")
    }
    function retryDue(t,now){
        const l=lineBy(t.lineId),s=stationBy(l,t.stationId)
        if(!s)return false
        const state=Observations.stationState(catalog,l,s,now)
        return t.command==="start"?state==="stop":state==="run"
    }
    function service(now){
        if(!activeWorkspace)return
        observe(now)
        if(historyDirty && now>=historyRetryAt)saveHistory()
        const pending=initialConnections;initialConnections=[]
        for(const w of pending){
            const t=w.target
            const decision=commands.connection(t.identity,t.intent||0,now,w.until,!!catalog.byDevice[t.owner]?.online)
            if(decision===StationCommands.Cancelled || !sameTarget(t))w.done("指令已撤销或配置已改变")
            else if(decision===StationCommands.Expired || commands.tick()>=t.expiresAt)w.done("连接超时，未下发")
            else if(decision===StationCommands.Dispatch)send(t,w.done,false)
            else initialConnections.push(w)
        }
        for(const h of holds.slice()){
            if(!commands.takeRetry(h.identity,h.intent,now,retryDue(h,now)))continue
            h.round++
            send(h,error=>{
                if(!commands.current(h.identity,h.intent))return
                const armed=commands.finish(h.identity,h.intent,true,!error,Date.now())
                const title=h.name+" · 保持"+labels[h.command]+" · 第 "+h.round+" 次补发"
                if(armed){notify(title+"已确认","INF",0);return}
                holds=holds.filter(item=>item!==h)
                const reason=error||"保持已失效"
                trace(h.actor,h.request,title+"未确认，已暂停 · "+reason,true)
                const serial=++sequence
                lastOutcome={serial,request:h.request,title,caption:title,complete:1,total:1,success:0,
                    firstError:reason,details:["已退出保持，请核对后重新操作 · "+reason]}
                notify(title+"未确认，已退出保持 · "+reason,"ERR",serial)
            },true)
        }
    }
    function holdStatus(h,now){
        if(h.awaitingFirst)return h.name+" · 等待首次写入确认"
        const line=lineBy(h.lineId),st=stationBy(line,h.stationId)
        if(!st)return h.name+" · 配置已改变"
        const state=Observations.stationState(catalog,line,st,now)
        const pending=state==="unknown" || state==="offline"?"等待读回":retryDue(h,now)?"未到位":"已到位"
        return h.name+" "+labels[h.command]+"（"+pending+(h.round?" · 补发 "+h.round+" 次":"")+"）"
    }
}
