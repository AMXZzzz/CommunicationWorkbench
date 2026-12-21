import QtQml
import "../Domain/MesObservations.js" as Observations

QtObject {
    required property var hub
    readonly property var flow:hub.flow

    function invoke(w,ticket,b,route){
        const done=data=>hub.reply(w,ticket,"","",JSON.stringify(data))
        const fail=(text,code="Rejected")=>hub.reply(w,ticket,code,text)
        if(!flow.activeWorkspace)return fail("现场工程未就绪")
        const now=Date.now()
        flow.observe(now)
        const l=flow.lineBy(b.lineId),s=flow.stationBy(l,b.stationId)
        const param=l?.params?.find(p=>p.id===b.paramId)
        if(b.lineId && !l || b.stationId && !s || b.paramId && !param)return fail("产线、工站或参数已移除")
        if(b.op==="alarms")return done(flow.activeAlarms)
        if(b.op==="history")return done(flow.history.map(a=>Object.assign({},a,{value:String(a.value??"")})))
        if(b.op==="snapshot" && l){
            const scoped=a=>a.lineId===b.lineId && (!s || !a.stationId || a.stationId===s.id)
            return done({state:s?Observations.stationState(flow.catalog,l,s,now):Observations.lineState(flow.catalog,l,now),
                holding:flow.holds.filter(scoped).map(h=>h.command),alarms:flow.activeAlarms.filter(scoped)})
        }
        if(b.op==="parameterRead" && param)return done(Observations.parameterReadback(flow.catalog,l,param,now))
        if(!w.owner)w.owner=Object.assign({active:true},hub.runtime.source(w.id))
        const audit=(kind,text,error="")=>hub.runtime.audit(w.id,kind,text+(error?" · "+error:""),!!error)
        if(b.op==="raise" || b.op==="clear"){
            if(!b.name.trim())return fail("请填写报警名称")
            if(b.op==="clear"){
                const cleared=flow.clearExtensionAlarms(w.id,"扩展已解除",b)
                if(cleared)audit("解除报警",b.name)
                return done(cleared)
            }
            if(!["alarm","warning","info"].includes(b.severity))return fail("无效的报警级别")
            const alarm=flow.raiseExtensionAlarm(w.id,b)
            audit("上报警情",alarm.name)
            return done(alarm)
        }
        if(!hub.canOperate(w))return fail("当前账号无权操作此扩展","AccessDenied")
        if(b.op==="ack"){
            const alarm=flow.activeAlarms.find(a=>a.key===b.key && a.raisedAt===b.raisedAt)
            if(!alarm)return fail("报警已变化，请刷新后重新确认")
            const error=flow.acknowledge(b.key,b.raisedAt)
            audit("确认报警",alarm.name,error)
            return error?fail(error):done(true)
        }
        if(!l)return fail("产线不存在")
        const scope=flow.scopeName(l,s)
        if(b.op==="cancelHold"){
            flow.cancelHold(l.id,b.stationId)
            audit("撤销保持",scope)
            return done(true)
        }
        const parameter=b.op==="parameterWrite"
        if(parameter){
            if(!param || !b.value.trim())return fail("请选择参数并填写下发值")
        }else if(b.op!=="execute" || !["start","stop","reset"].includes(b.command))return fail("不支持的操作")
        const check=()=>{
            if(parameter)return flow.pendingGroups?"等待当前指令应答":""
            if(b.command==="reset")return flow.resetReview(l.id,b.stationId)
            return s?flow.stationDisabledReason(s,b.command):flow.lineDisabledReason(l,b.command)
        }
        const reason=check()
        if(reason)return fail(reason)
        const list=()=>flow.targets(l.id,b.stationId,b.command,b.value,b.paramId)
        const targets=list(),expected=JSON.stringify(targets)
        if(!targets.some(t=>t.wire))return fail("未绑定可写点位")
        const title=parameter?"下发 "+param.name:flow.labels[b.command]
        const submit=confirmed=>{
            if(!hub.canOperate(w) || (route && !hub.hooks.lease(w,route)))return fail("当前账号无权操作此扩展或 Hook 已结束","AccessDenied")
            if(JSON.stringify(list())!==expected)return fail("目标配置已改变，请重新核对")
            const problem=check()
            if(problem)return fail(problem)
            const finish=(g,items)=>done({total:g.total,success:g.success,details:g.details,items})
            const owner=route?Object.assign({},w.owner,{parent:w.owner,valid:()=>hub.hooks.lease(w,route)}):w.owner
            const error=parameter?flow.parameter(l.id,param.id,b.value,confirmed,finish,owner)
                :flow.execute(l.id,b.stationId,b.command,confirmed,null,owner,finish)
            audit(title,scope+" · "+hub.user,error)
            if(error)fail(error)
        }
        const running=parameter?(l.stations||[]).filter(st=>Observations.stationState(flow.catalog,l,st,now)==="run"):[]
        if(b.command==="stop" || parameter && !running.length)return submit(false)
        const lines=[scope]
        if(parameter)lines.push(param.name+" → "+b.value+(param.unit?" "+param.unit:"")+" · 运行中 "+running.map(st=>Observations.stationName(flow.catalog,st)).join("、"))
        for(const target of targets)lines.push(flow.targetDescription(target))
        if(b.command==="start" && targets.some(t=>t.wire && t.stateWire))
            lines.push("每 5 秒核对工站状态，偏离目标时重新下发。可撤销保持。")
        hub.ask(w,ticket,"确认"+title,lines.join("\n"),"field",yes=>{
            if(yes)submit(true)
            else {audit(title,scope,"用户取消");fail("用户已取消下发","Cancelled")}
        })
    }
}
