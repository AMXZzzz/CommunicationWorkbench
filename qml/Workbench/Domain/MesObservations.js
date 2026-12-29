.pragma library
.import "MonitorValues.js" as Values
.import "BindingCatalog.js" as Bindings

function freshReading(row,now) {
    return !!row.lastReadAt && now-row.lastReadAt<=Bindings.freshnessMs(row)
}
function sample(catalog,owner,key,now) {
    const row=Bindings.point(catalog,key,owner,"read")
    if(!catalog.byDevice[owner]?.online || !row || !row.poll || row.error || row.stale || row.awaitingRead)return null
    if(!freshReading(row,now))return null
    return row.lastReadValue
}
function state(catalog,owner,key,map,now) {
    if(!catalog.byDevice[owner]?.online)return "offline"
    const value=sample(catalog,owner,key,now)
    if(value===null || !map)return "unknown"
    for(const i of [2,0,1])if(Values.compare(value,map[i])===0)return ["run","stop","alarm"][i]
    // Manual and aging are operating modes. Keep the running-line write confirmation.
    for(const i of [3,4])if(String(map[i]??"").trim() && Values.compare(value,map[i])===0)return "run"
    return "unknown"
}
function stationState(catalog,line,station,now) {
    if(!line || !station)return "unknown"
    return state(catalog,station.deviceId,station.bindings?.state,station.useLineMapping===false?station.mapping:line.mapping,now)
}
function stationMode(catalog,line,station,now,category) {
    const map=station.useLineMapping===false?station.mapping:line.mapping
    if(!map || ![3,4].some(i=>String(map[i]??"").trim()))return ""
    if(category==="stop")return "待机"
    if(category!=="run")return ""
    const v=sample(catalog,station.deviceId,station.bindings?.state,now)
    if(v===null)return ""
    if(Values.compare(v,map[0])===0)return "自动"
    return String(map[3]??"").trim() && Values.compare(v,map[3])===0?"手动":"老化"
}
function stationName(catalog,s){return s?.followDeviceName?(catalog.byDevice[s.deviceId]?.name || s.name):s?.name}
function controlGuide(catalog,line){
    const stations=line.stations||[]
    if(!stations.length)return {page:"lines",lineId:line.id,stationId:"",role:"",deviceId:"",message:"还没有工站，去添加"}
    const reasons={missing:0,readonly:0,offline:0}
    const firstTarget={}
    function block(st,key){
        if(!key)return ""
        const row=Bindings.rowFor(catalog,key)
        if(!row || !catalog.byDevice[st.deviceId] || Bindings.deviceOf(row,catalog.devices)!==st.deviceId)return "missing"
        if(!Bindings.permits(row,"write"))return "readonly"
        return catalog.byDevice[st.deviceId].online?"":"offline"
    }
    for(const st of stations){
        const issue=block(st,st.bindings?.start)
        if(issue){
            reasons[issue]++
            if(!firstTarget[issue])firstTarget[issue]=st
        }
    }
    for(const [kind,page,message] of [["missing","lines"," 站的启动变量已失效，去重选"],
                                       ["readonly","variables"," 站的启动变量只读，去改方向"],["offline","devices"," 站未连接，去连接设备"]])
        if(reasons[kind]){
            const st=firstTarget[kind]
            return {page:page,lineId:line.id,stationId:st?.id||"",role:"start",deviceId:st?.deviceId||"",message:reasons[kind]+message}
        }
    return null
}
function hasStatePoint(line){
    return !!line.stateKey || (line.stations||[]).some(s=>!!s.bindings?.state)
}
function commandBadge(catalog,line,holds,now,hasActiveAlarm=false,states=(line.stations||[]).map(s=>stationState(catalog,line,s,now))){
    const state=lineState(catalog,line,now,states)
    const base={run:"运行",stop:"停止",alarm:"报警",offline:"离线",unknown:"等待读取"}
    if(hasActiveAlarm || state==="alarm" || states.includes("alarm"))return "报警"
    if(state==="unknown" && !hasStatePoint(line))return "未采集状态"
    const active=holds.filter(h=>h.lineId===line.id)
    if(!active.length && !line.stateKey && states.includes("run") && states.includes("stop"))return "部分停机"
    if(!active.length || state==="unknown" || state==="offline")return base[state]
    if(active.some(h=>h.command==="start") && active.some(h=>h.command==="stop"))return "启停并存"
    const start=active[0].command==="start"
    const settled=active.every(h=>states[line.stations.findIndex(s=>s.id===h.stationId)]===(start?"run":"stop"))
    return start?(settled?"已启动":"启动中"):(settled?"已停止":"停止中")
}
function stationHint(catalog,line,station,now) {
    const owner=station.deviceId,key=station.bindings?.state
    if(!catalog.byDevice[owner]?.online)return ""
    if(!key)return ""
    const row=Bindings.point(catalog,key,owner,"read")
    if(!row)return "状态点位已失效"
    if(row.error)return "状态读取失败 · "+(row.value||"")
    if(!row.poll)return "状态点位未开轮询"
    if(row.awaitingRead || !row.lastReadAt)return "等待新状态采样"
    const current=sample(catalog,owner,key,now)
    if(current===null)return "状态读值已陈旧"
    return stationState(catalog,line,station,now)==="unknown"?"状态值 "+current+" 不在映射中":""
}
function booleanParameter(catalog,line,param){
    const keys=(line.stations||[]).map(s=>s.paramBindings?.[param.id]).filter(Boolean)
    if(param.variableKey)keys.push(param.variableKey)
    return keys.length>0 && keys.every(key=>Bindings.rowFor(catalog,key)?.kind==="Bool")
}
function parameterReadback(catalog,line,param,now){
    if(!line)return {details:"",mixed:false,summary:"—"}
    const stations=line.stations||[], readings=[],unique=new Set()
    function add(name,owner,key){
        const current=sample(catalog,owner,key,now),text=Values.displayDecimal(current,param.precision)
        if(text!==null)unique.add(text)
        readings.push(name+" · "+(key?(text===null?"—":text+(param.unit?" "+param.unit:"")):"未绑定"))
    }
    if(param.variableKey)add("线主控",line.masterDeviceId,param.variableKey)
    for(const s of stations)add(stationName(catalog,s),s.deviceId,s.paramBindings?.[param.id])
    const first=unique.values().next().value
    return {details:readings.join("\n"),mixed:unique.size>1,summary:unique.size>1?"不一致":first===undefined?"—":first+(param.unit?" "+param.unit:"")}
}
function lineState(catalog,line,now,states) {
    if(line.stateKey)return state(catalog,line.masterDeviceId,line.stateKey,line.mapping,now)
    const stations=line.stations||[]
    const all=states || stations.map(s=>stationState(catalog,line,s,now))
    const list=all.filter((_,i)=>!!stations[i].bindings?.state)
    if(!list.length)return all.every(s=>s==="offline")?"offline":"unknown"
    if(list.includes("alarm"))return "alarm"
    if(list.every(s=>s==="offline"))return "offline"
    if(list.includes("run"))return "run"
    return list.every(s=>s==="stop")?"stop":"unknown"
}
function rawSolo(device,solo){
    return !solo.metrics?.length && (device?.protocol==="raw-tcp" || device?.protocol==="raw-serial")
}
function soloStale(catalog,solo,now){
    const device=catalog.byDevice[solo.deviceId]
    if(!device?.online)return true
    // A raw channel receives events, so silence between triggers is normal.
    if(!solo.metrics?.length)return !rawSolo(device,solo)
    return solo.metrics.some(m=>sample(catalog,solo.deviceId,m.variableKey,now)===null)
}
function overview(catalog,lines,now){
    const used=new Set()
    let running=0,offline=0,stations=0,solos=0
    for(const line of lines){
        used.add(line.stateKey)
        for(const k of line.kpis||[])used.add(k.variableKey)
        for(const r of line.rules||[])used.add(r.variableKey)
        for(const p of line.params||[])used.add(p.variableKey)
        for(const st of line.stations||[]){
            stations++
            const state=stationState(catalog,line,st,now)
            if(state==="run")running++
            if(state==="offline")offline++
            used.add(st.bindings?.state);used.add(st.valueKey)
            for(const k of Object.values(st.paramBindings||{}))used.add(k)
            for(const rule of st.rules||[])used.add(rule.variableKey)
        }
        for(const s of line.solos||[]){
            solos++
            if(soloStale(catalog,s,now))offline++
            for(const m of s.metrics||[])used.add(m.variableKey)
        }
    }
    let latest=0,period=0,live=false
    for(const key of used){
        const row=Bindings.rowFor(catalog,key)
        if(!row?.poll)continue
        latest=Math.max(latest,row.lastReadAt||0)
        period=Math.min(period||Infinity,row.period||200)
        if(sample(catalog,Bindings.deviceOf(row,catalog.devices),key,now)!==null)live=true
    }
    return {stations:stations,solos:solos,running:running,offline:offline,latest:latest,period:period,live:live}
}
function clock(previous,state,now) {
    const v=Object.assign({stopped:0,unobserved:0,seenRun:false,sawStop:false,sawGap:false},previous)
    if(previous)now=Math.max(previous.at,now)
    const elapsed=previous?Math.max(0,now-v.at):0
    if(v.state==="unknown" || v.state==="offline")v.unobserved+=elapsed
    if(v.seenRun && (v.state==="stop" || v.state==="alarm"))v.stopped+=elapsed
    if(state==="run"){v.seenRun=true;v.sawGap=false;v.sawStop=false;v.stopped=0;v.unobserved=0}
    else if(state==="unknown" || state==="offline")v.sawGap=true
    else if(v.seenRun)v.sawStop=true
    v.at=now;v.state=state
    return v
}
function duration(ms) {
    const n=Math.floor(ms/1000)
    const days=Math.floor(n/86400)
    return (days?days+".":"")+[Math.floor(n/3600)%24,Math.floor(n/60)%60,n%60].map(v=>String(v).padStart(2,"0")).join(":")
}
function stationAlarms(alarms,lineId) {
    const grouped=new Map()
    for(const alarm of alarms) {
        if(!alarm.stationId || alarm.lineId!==lineId)continue
        if(!grouped.has(alarm.stationId))grouped.set(alarm.stationId,[])
        grouped.get(alarm.stationId).push(alarm)
    }
    const rank={alarm:0,warning:1,info:2}
    for(const group of grouped.values())
        group.sort((a,b)=>(rank[a.severity]??2)-(rank[b.severity]??2) || a.raisedAt-b.raisedAt)
    return grouped
}
function occurrenceId(alarm) { return JSON.stringify([alarm.key, alarm.raisedAt]) }
function mergeHistory(first,second){
    const seen=new Set(),merged=[]
    for(const event of first.concat(second)){
        const id=JSON.stringify([event.key,event.raisedAt,event.endedAt])
        if(!seen.has(id)){seen.add(id);merged.push(event)}
    }
    return merged.sort((a,b)=>b.endedAt-a.endedAt || b.raisedAt-a.raisedAt).slice(0,200)
}
function observations(catalog,lines,previous,now) {
    const old=new Map(previous.map(a=>[a.key,a])),active=[],ended=[]
    for(const line of lines) {
        const owners=[{id:"",name:"整线",deviceId:line.masterDeviceId,rules:line.rules}].concat(line.stations||[])
        for(const owner of owners)for(const rule of owner.rules||[]) {
            const key=JSON.stringify([line.id,owner.id,rule.id]),prior=old.get(key)
            old.delete(key)
            const current=sample(catalog,owner.deviceId,rule.variableKey,now)
            const hit=current===null?null:Values.triggered(current,rule)
            if(!prior && hit!==true)continue
            const device=catalog.byDevice[owner.deviceId],point=Bindings.rowFor(catalog,rule.variableKey)
            const definition=JSON.stringify([owner.deviceId,rule.variableKey,rule.op,rule.threshold,Bindings.signalSignature(device,point)])
            if(prior && definition!==prior.definition)ended.push(Object.assign({},prior,{endedAt:now,reason:"规则或信号来源已更改"}))
            const last=prior && definition===prior.definition?prior:null
            if(last && hit===false){ended.push(Object.assign({},last,{endedAt:now,reason:"条件已恢复",value:current}));continue}
            if(!last && hit!==true)continue
            active.push({key:key,variableKey:rule.variableKey,definition:definition,lineId:line.id,lineName:line.name,stationId:owner.id,deviceId:owner.deviceId,stationName:stationName(catalog,owner),
                name:rule.name||stationName(catalog,owner)+" · "+(point?.name || "报警"),code:rule.code||"",severity:rule.severity,advice:rule.advice||"",raisedAt:last?.raisedAt??Math.max(now,(prior?.raisedAt||0)+1),
                ackedAt:last?.ackedAt||0,waiting:hit===null,value:current??last?.value,variable:point?.name||rule.variableKey,
                device:device?.name||owner.deviceId,endpoint:device?.endpoint||"",address:point?.address||"",
                condition:(Values.labels[rule.op]||rule.op)+(rule.op==="on"||rule.op==="off"?"":" "+rule.threshold)})
        }
    }
    old.forEach(a=>ended.push(Object.assign({},a,{endedAt:now,reason:"规则已移除"})))
    return {active:active,ended:ended}
}
