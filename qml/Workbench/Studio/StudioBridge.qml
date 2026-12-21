import QtQuick

// Extension registrations and outstanding calls belong to a specific host process.
QtObject {
    id:bridge
    required property var runtime
    readonly property var studio:runtime.studio
    readonly property var workspace:runtime.workspace
    readonly property var flow:workspace.workflow
    readonly property var hooks:workspace.hooks
    readonly property StudioProduction production:StudioProduction {hub:bridge}
    readonly property var routes:new Map()
    property int sequence:0
    property var actions:[]
    property var prompt:null
    readonly property string user:studio.access?.user||""
    readonly property bool allowed:!!prompt && prompt.user===user && canOperate(prompt.worker)
    onAllowedChanged:if(prompt && !allowed)Qt.callLater(()=>{if(prompt && !allowed)answer(false)})
    readonly property Connections alarms:Connections {
        target:bridge.flow
        function onAlarmRaised(alarm){bridge.runtime.broadcast({op:"alarm",alarm})}
        function onAlarmEnded(alarm){bridge.runtime.broadcast({op:"alarmCleared",alarm})}
    }
    function live(w){
        return !w.stopped && !runtime.quitting && !workspace.stopping && runtime.workers.get(w.id)===w
    }
    function canOperate(w){
        if(!live(w))return false
        if(studio.access?studio.access.canConfigure:studio.editing)return true
        const index=studio.projects.findIndex(p=>p.id===w.id)
        return !!studio.access?.canOperate && !w.debug && index>=0 && !!w.hash && studio.info(index).approved===w.hash
    }
    function reply(w,ticket,code="",error="",value="null"){
        if(live(w))w.process.send({op:"return",ticket,code,error,value})
    }
    function ask(w,ticket,title,message,kind,finish){
        if(!canOperate(w))return reply(w,ticket,"AccessDenied","当前账号无权操作此扩展")
        if(prompt)return reply(w,ticket,"Busy","请先处理当前扩展对话框")
        prompt={worker:w,user:bridge.user,ticket,title,message,kind,finish}
    }
    function answer(accepted){
        const p=prompt
        if(!p)return
        prompt=null
        if(!live(p.worker))return
        if(p.user!==user || !canOperate(p.worker))
            return reply(p.worker,p.ticket,"AccessDenied","账号或任务授权已变化")
        p.finish(accepted)
    }
    function enabled(item){
        const action=actions.find(a=>a.key===item.key)
        return !!action && runtime.status(action.worker.id)==="运行中" && !action.busy && canOperate(action.worker)
    }
    function trigger(item){
        if(!enabled(item))return false
        const action=actions.find(a=>a.key===item.key)
        const w=action.worker
        actions=actions.map(a=>a===action?Object.assign({},a,{busy:true}):a)
        runtime.audit(w.id,"扩展操作",user+" · "+action.title)
        w.process.send({op:"uiAction",id:action.id})
        return true
    }
    function providers(){
        const all=[]
        runtime.workers.forEach(w=>{
            if(live(w) && w.since && w.services)
                for(const name of w.services)if(!hooks.privateService(name))all.push({project:w.id,name})
        })
        return all
    }
    function cancel(route,r){
        routes.delete(route)
        if(live(r.to))r.to.process.send({op:"serviceCancel",route})
    }
    function release(w){
        hooks.release(w)
        if(prompt?.worker===w)prompt=null
        actions=actions.filter(a=>a.worker!==w)
        routes.forEach((r,route)=>{
            if(r.from===w)cancel(route,r)
            else if(r.to===w){
                routes.delete(route)
                reply(r.from,r.ticket,"ServiceUnavailable","服务工程已停止")
            }
        })
        if(w.owner?.active)flow.releaseExtension(w.owner)
    }
    function invoke(w,ticket,b,routeId){
        if(routeId && !hooks.lease(w,routeId))return reply(w,ticket,"Rejected","Hook 调用已结束")
        switch(b.op){
        case "services":return reply(w,ticket,"","",JSON.stringify(providers()))
        case "call":{
            if(b.project==="@workbench")return hooks.rpc(w,ticket,b,routeId)
            if(hooks.privateService(b.name))return reply(w,ticket,"AccessDenied","不能直接调用内部 Hook 服务")
            const to=runtime.workers.get(b.project)
            if(!to?.since || !live(to) || !to.services?.has(b.name))
                return reply(w,ticket,"ServiceUnavailable","服务未运行或未注册 · "+b.project+" / "+b.name)
            const route=++sequence
            routes.set(route,{from:w,to,ticket})
            to.process.send({op:"service",route,name:b.name,payload:b.payload})
            return
        }
        case "message":case "confirm":
            return ask(w,ticket,b.title,b.message,b.op,yes=>reply(w,ticket,"","",JSON.stringify(yes)))
        default:return production.invoke(w,ticket,b,routeId)
        }
    }
    function receive(w,p){
        switch(p.op){
        case "invoke":
            try{
                invoke(w,p.ticket,p.body,p.hook)
                if(prompt?.worker===w && prompt.ticket===p.ticket)prompt.hook=p.hook
            }
            catch(e){reply(w,p.ticket,"InvalidRequest",String(e))}
            break
        case "cancelInvoke":
            hooks.cancelInvoke(w,p.ticket)
            routes.forEach((r,route)=>{if(r.from===w && r.ticket===p.ticket)cancel(route,r)})
            if(prompt?.worker===w && prompt.ticket===p.ticket)prompt=null
            break
        case "serviceRegister":
            if(!w.services)w.services=new Set()
            w.services.add(p.name)
            try { hooks.register(w,p.name,true) }
            catch(e){runtime.report(w.id,String(e),"ERR");runtime.stop(w.id,"Hook 注册失败")}
            break
        case "serviceRemove":
            w.services?.delete(p.name)
            try { hooks.register(w,p.name,false) }
            catch(e){runtime.report(w.id,String(e),"ERR");runtime.stop(w.id,"Hook 注销失败")}
            break
        case "serviceResult":{
            if(hooks.complete(p.route,w,p.error,p.value))break
            const r=routes.get(p.route)
            if(r?.to!==w)break
            routes.delete(p.route)
            reply(r.from,r.ticket,p.error?"ServiceError":"",p.error,p.value)
            break
        }
        case "uiRegister":
            actions=actions.concat([{key:++sequence,worker:w,id:p.id,title:p.title,group:p.group,busy:false}])
            break
        case "uiRemove":actions=actions.filter(a=>a.worker!==w || a.id!==p.id);break
        case "uiDone":
            actions=actions.map(a=>a.worker===w && a.id===p.id?Object.assign({},a,{busy:false}):a)
            if(p.error)workspace.showNotice(p.error,"ERR",runtime.source(w.id).name)
            break
        case "notify":workspace.showNotice(p.message,"INF",runtime.source(w.id).name);break
        default:return false
        }
        return true
    }
}
