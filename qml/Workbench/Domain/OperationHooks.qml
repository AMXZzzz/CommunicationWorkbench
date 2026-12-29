import QtQml
import Workbench.Operations

// One dispatcher per field project, including headless sessions. Only the
// desktop bridge can run extensions. A saved guard must never silently vanish.
QtObject {
    id: hooks
    required property var workspace
    property var bridge: null
    property var guards: []
    readonly property HookCoordinator coordinator: HookCoordinator {
        id:scheduler
        onAborted:(route,reason)=>hooks.abort(route,reason)
    }
    property alias timeoutMs:scheduler.timeoutMs
    readonly property int activeCount:scheduler.activeCount
    readonly property int pendingCount:scheduler.pendingCount
    // Only the script continuation and its application context live here.
    readonly property var callbacks:new Map()
    readonly property var builtins: ["参数下发","整线启动","整线停止","整线复位","工站启动","工站停止","工站复位","变量写入"]
    function rule(d){
        const item={project:d.project,action:d.action,lineId:d.lineId,targetId:d.targetId,phase:d.phase,priority:d.priority}
        if(d.slotTemplate){item.slotTemplate=d.slotTemplate;item.slotKey=d.slotKey}
        return item
    }
    function signatures(list){return list.map(d=>JSON.stringify(rule(d))).sort().join("\n")}
    function sync(w){
        const prior=guards.filter(d=>d.project===w.id)
        const current=bridge.router.definitions(w.process).filter(d=>d.phase!=="after").map(rule)
        if(signatures(prior)===signatures(current))return
        // Debug sessions and operator starts cannot remove persisted checks.
        if(w.debug || !bridge.studio.editing)return
        const next=guards.filter(d=>d.project!==w.id).concat(current)
        const error=workspace.commit({operationHooks:next})
        if(error)throw Error("无法保存 Hook 绑定 · "+error)
        guards=next
        bridge.runtime.audit(w.id,"Hook 绑定","前置与替代规则 "+current.length+" 条")
    }
    function matches(d,c){
        return d.action===c.Action && (!d.lineId || d.lineId===c.LineId) &&
            (!d.targetId || d.targetId===(c.ParameterId||c.StationId||c.VariableId||"")) && slotMatches(d,c)
    }
    // The same predicate applies to live registrations and persisted guards, even in --serve.
    function slotMatches(d,c){
        if(!d.slotTemplate)return true
        return !!c.Targets?.some(t=>{
            const slot=workspace.variables.rowFor(t.VariableId)?.slotId
            if(!slot)return false
            try {
                const pair=JSON.parse(slot)
                return Array.isArray(pair) && pair.length===2 && pair[0]===d.slotTemplate && pair[1]===d.slotKey
            } catch(e) {return false}
        })
    }
    function handlers(c){
        if(!bridge)return []
        return bridge.router.handlers(c.Action,c.LineId||"",c.ParameterId||c.StationId||c.VariableId||"")
            .filter(d=>slotMatches(d,c))
            .map(d=>Object.assign({},d,{worker:bridge.runtime.workers.get(d.project)}))
            .filter(d=>d.worker && bridge.live(d.worker))
    }
    function required(c){return guards.filter(d=>matches(d,c))}
    function available(d){
        return bridge?.canOperate(d.worker) && bridge.router.provides(d.worker.process,d.service)
    }
    function failure(error,cancelled=false){return {Success:false,Error:String(error),Cancelled:cancelled,Data:"null"}}
    function complete(route,w,error,value){
        const r=callbacks.get(route)
        if(!r || r.to!==w || !scheduler.complete(route,w.process))return false
        resolve(route,r,error,value)
        return true
    }
    function resolve(route,r,error,value){
        callbacks.delete(route)
        if(!error && (!available(r.d) || r.op.user!==bridge.user))error="Hook 工程已停止、注销或授权已改变"
        let data
        if(!error){
            try{data=JSON.parse(value);if(!data || typeof data!=="object")throw Error()}
            catch(e){error="Hook 返回数据无效"}
        }
        r.finish(error? r.d.project+" · "+error:"",data)
    }
    function abort(route,error){
        const r=callbacks.get(route)
        if(!r)return
        if(bridge.live(r.to))r.to.process.send({op:"serviceCancel",route})
        if(bridge.prompt?.hook===route)bridge.prompt=null
        resolve(route,r,error,"")
    }
    function release(w){scheduler.release(w.process)}
    function cancelInvoke(w,ticket){scheduler.cancelInvoke(w.process,ticket)}
    function cancelStarts(line,station){scheduler.cancelStarts(line,station||"")}
    function lease(w,route){
        const r=callbacks.get(route)
        return !!r && r.to===w && scheduler.leased(route,w.process) && r.op.user===bridge.user && available(r.d) && !workspace.stopping
    }
    function call(op,d,next,finish){
        if(!available(d))return finish(d.project+" · Hook 未运行或未授权")
        const route=scheduler.open(op.ctx.OperationId,d.worker.process,!!next)
        if(!route)return finish("Hook 调用已取消")
        callbacks.set(route,{op,to:d.worker,d,next,finish})
        d.worker.process.send({op:"service",route,hook:route,name:d.service,payload:JSON.stringify(op.ctx)})
    }
    function rpc(w,ticket,b,route){
        const done=result=>bridge.reply(w,ticket,"","",JSON.stringify(result))
        const data=JSON.parse(b.payload)
        if(!bridge.canOperate(w))return done(failure("当前账号无权操作此扩展"))
        if(b.name==="next"){
            const r=callbacks.get(route)
            if(!r || r.to!==w || !r.next || typeof data.OperationId!=="string" ||
                    !scheduler.forward(route,w.process,data.OperationId))
                return done(failure("仅可在 Replace 中转交一次"))
            return r.next(data,result=>{scheduler.resume(route);done(result)})
        }
        if(b.name!=="execute" || !data.action?.trim() || builtins.includes(data.action) ||
                (data.body && (!data.body.startsWith("@body/") || !bridge.router.provides(w.process,data.body))))
            return done(failure("请使用独立的自定义操作名称或调用内置操作的正式入口"))
        const ctx={Action:data.action,Name:data.action,Source:w.id,Data:data.data,Value:""}
        const original=(op,reply)=>{
            if(!data.body)return reply({Success:true,Error:"",Data:ctx.Data})
            call(op,{worker:w,project:w.id,service:data.body},null,(err,result)=>
                reply(err || typeof result?.Success!=="boolean"?failure(err||"自定义操作没有返回结果"):result))
        }
        dispatch(ctx,original,done,()=>bridge.canOperate(w)?"":"调用工程已停止或无权操作",{worker:w,ticket})
    }
    // Return false for the untouched fast path. Every accepted interception
    // completes once, also on veto, timeout, dependency failure or partial I/O.
    function dispatch(ctx,original,finish,validate,caller){
        const list=handlers(ctx), expected=required(ctx)
        if(!caller && !list.length && !expected.length)return false
        const id=scheduler.begin(ctx.Action,ctx.LineId||"",ctx.ParameterId||ctx.StationId||ctx.VariableId||"",
                                 caller?.worker?.process||null,caller?.ticket||0)
        if(!id){
            finish(failure(ctx.Action+" 正在执行，不能重复或递归调用",true))
            return true
        }
        ctx.OperationId=id
        ctx.OriginalValue=ctx.Value||""
        ctx.Data=ctx.Data||"null"
        const before=list.filter(d=>d.phase==="before"),replace=list.filter(d=>d.phase==="replace"),after=list.filter(d=>d.phase==="after")
        const gates=before.concat(replace)
        const user=bridge?.user
        const op={ctx,user}
        let revoked=""
        function check(){
            const cancelled=revoked||scheduler.cancellation(id)
            if(workspace.stopping || cancelled)return cancelled||"工作台正在退出"
            if(user!==bridge?.user)return "账号已改变，请重新操作"
            if(signatures(expected)!==signatures(required(ctx)))return "Hook 绑定已改变，请重新操作"
            const missing=expected.find(d=>!gates.some(g=>signatures([g])===signatures([d])))
            if(missing)return missing.project+" · 必需的 Hook 工程未运行"
            const starting=gates.find(d=>!d.worker.since && d.worker!==caller?.worker)
            if(starting)return starting.project+" · Hook 工程正在启动"
            if(!gates.every(available) || expected.length>gates.length ||
               handlers(ctx).some(d=>d.phase!=="after" && !gates.some(g=>g.registration===d.registration)))return "Hook 注册或授权已改变，请重新操作"
            return validate?.()||""
        }
        op.valid=()=>!check()
        function end(result){
            if(!scheduler.beginAfter(id))return
            ctx.Result=result
            function report(i){
                if(i===after.length || workspace.stopping){
                    revoked=scheduler.cancellation(id)
                    scheduler.finish(id)
                    finish(result)
                    return
                }
                call(op,after[i],null,error=>{
                    if(error)workspace.showNotice(ctx.Action+" · After 失败 · "+error,"ERR","Hook")
                    report(i+1)
                })
            }
            report(0)
        }
        function update(data){
            if(typeof data.Value!=="string" || typeof data.Data!=="string")return "Hook 返回的参数无效"
            if(ctx.Value!==data.Value){
                if(ctx.Action!=="变量写入" && (ctx.Action!=="参数下发" || !data.Value.trim()))return "此操作不允许修改为该值"
                ctx.Value=ctx.Action==="变量写入"?data.Value:data.Value.trim()
                ctx.Targets=ctx.Targets.map(t=>Object.assign({},t,{Value:ctx.Value}))
            }
            ctx.Data=data.Data
            return ""
        }
        function run(i,reply){
            const issue=check()
            if(issue)return reply(failure(issue,true))
            if(i===replace.length){
                try{original(op,reply)}catch(e){reply(failure(String(e)))}
                return
            }
            let forwarded=false,child=null,returned=false,postError=""
            const forwardedResult=()=>{
                // Preserve the actual per-station receipts, but do not report a completed
                // parameter operation if the subsequent handshake failed.
                if(postError && child.Success && ctx.Action==="参数下发")
                    return Object.assign({},child,{Success:false,Error:postError})
                return child
            }
            const next=(data,done)=>{
                forwarded=true
                const submit=result=>{
                    child=result
                    done(result)
                    if(returned)reply(forwardedResult())
                }
                const error=update(data)
                if(error)submit(failure(error,true))
                else run(i+1,submit)
            }
            call(op,replace[i],next,(error,result)=>{
                returned=true
                if(forwarded){
                    // A wrapper cannot turn a real failed or partial write into a success.
                    if(caller && child){
                        reply(error || typeof result?.Success!=="boolean"?failure(error||"自定义操作未返回结果"):result)
                        return
                    }
                    if(error)workspace.showNotice("转交后 Hook 异常 · "+error,"ERR","Hook")
                    postError=error || (result?.Success===false ? result.Error||"扩展执行失败" : "")
                    if(child)reply(forwardedResult())
                    return
                }
                if(error || typeof result?.Success!=="boolean")return reply(failure(error||"替代操作未返回结果"))
                reply(Object.assign({},result,{Replaced:true,Items:[]}))
            })
        }
        function inspect(i){
            const error=check()
            if(error)return end(failure(error,true))
            if(i===before.length)return run(0,end)
            call(op,before[i],null,(err,data)=>{
                const reason=err || data.Veto || update(data)
                if(reason)end(failure(reason,true))
                else inspect(i+1)
            })
        }
        inspect(0)
        return true
    }
}
