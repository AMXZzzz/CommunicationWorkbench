import QtQuick
import Workbench.Editor
import "Bindings.js" as Code

QtObject {
    id: engine
    required property var studio
    readonly property var workspace: studio.workspace
    readonly property StudioBridge bridge:StudioBridge {runtime:engine}
    Component.onCompleted: workspace.hooks.bridge=bridge
    readonly property EventHistory history:EventHistory {}
    readonly property var vars: workspace.variables
    readonly property var live: vars.live
    readonly property var workers: new Map()
    readonly property var reloads: new Map()
    readonly property Timer reloadTimer: Timer {interval:400;onTriggered:engine.reloadCatalogs()}
    // Only a running, opted-in binary may follow an engineer's configuration edit.
    // An edited assembly, logout, explicitly stopped project or debug run needs a fresh start.
    function rebind(w,reason){
        if(w.stopped)return
        if(w.runtimeCatalog && w.since && !w.debug && studio.editing && !checks.has(w.id)
                && !quitting && !workspace.stopping && !workspace.transientPreview)
            w.refresh={version:w.version,user:studio.access?.user||""}
        stop(w.id,reason)
    }
    function reloadCatalogs(){
        for(const [id,request] of Array.from(reloads)){
            reloads.delete(id)
            const index=studio.projects.findIndex(p=>p.id===id)
            if(index<0 || quitting || workspace.stopping || workers.has(id) || checks.has(id)
                    || !studio.editing || request.user!==(studio.access?.user||"")
                    || deployments[id]?.version!==request.version)continue
            loadGenerated(index,"start",0,request)
        }
    }
    function configurationProblem(){
        for(const w of workers.values()){
            if(w.stopped)continue
            if(w.holds.size)return w.id+" · "+w.holds.values().next().value+"，请等待任务结束"
            if(w.runtimeCatalog && workspace.hooks.activeCount)return "扩展正在执行现场操作，请等待回执"
        }
        return ""
    }
    property var states: ({})
    property var plans: ({})
    property bool quitting:false
    readonly property StudioRouter router: StudioRouter {
        source: engine.live
        onMaintenance: message => engine.report("版本管理",message,"WRN")
    }
    signal plansChangedByUser()
    property var deployments: ({})
    readonly property var checks: new Map()
    property var busyIds: []
    signal completed(int ticket,var result)
    function reply(ticket,result) { if(ticket) completed(ticket,result) }
    function idle(id) { return deployments[id]?.version ? "已停止" : "待加载" }
    function status(id) {return Object.prototype.hasOwnProperty.call(states,id)?states[id]:idle(id)}
    function setStatus(id,state) {
        const next=Object.assign({},states)
        next[id]=state
        states=next
    }
    function running() { return studio.projects.map(p=>p.id).filter(id=>status(id)==="运行中") }
    function broadcast(packet) {
        workers.forEach(w=>{if(!w.stopped)w.process.send(packet)})
    }
    function report(id,text,level="INF") {
        studio.log(level==="ERR"?"错误":id,level==="ERR"?id+" · "+text:text)

    }
    function setPlan(id,hash) {
        if(quitting) return
        const next=Object.assign({},plans)
        if(hash) next[id]=hash
        else delete next[id]
        plans=next
        plansChangedByUser()
    }
    // Saving a draft must not change a running deployment or authorize a new one.
    function lineBinding() {return router.fingerprint({lines:Code.lineSchema(workspace.lineRecords)})}
    function binding() {return router.fingerprint({sdk:"3.0",lines:lineBinding(),schema:Code.schema(Code.snapshot(studio))})}
    function hashFor(index) {
        if(!studio.projects[index])return ""
        const d=deployments[studio.projects[index].id]
        return d ? router.authorization(d,binding()) : ""
    }
    function commitVersion(index,deployment) {
        const id=studio.projects[index].id
        deployments=Object.assign({},deployments,{[id]:deployment})
        const meta=studio.info(index)
        if(meta.approved && meta.approved!==hashFor(index))
            studio.updateInfo(index,Object.assign({},meta,{approved:""}))
        setPlan(id,"")
    }
    function canRequest(id,action) {
        const w=workers.get(id)
        return !w?.stopped && !w?.holds.size && router.canRequest(id,action)
    }
    function loadGenerated(index,mode,ticket=0,refresh=null) {
        const id=studio.projects[index].id, w=workers.get(id)
        reloads.delete(id)
        if(!["start","restart","debug"].includes(mode) || !studio.editing || quitting || studio.loadFailed || workspace.transientPreview ||
           !canRequest(id,mode) || !studio.prepare() || studio.projects[index]?.id!==id) {
            reply(ticket,{error:"无法加载，请检查工程状态和权限"})
            return
        }
        const stamp=binding(), owner=studio.access?.user||""
        const process=router.reserve(id,true)
        if(!process)return reply(ticket,{error:"工程正在校验"})
        checks.set(id,process)
        busyIds=Array.from(checks.keys())
        if(!w)setStatus(id,"校验中")
        audit(id,"校验",({start:"启动",restart:"重启",debug:"调试"})[mode]+" · "+owner)
        let version="", failure=""
        process.packet.connect(p=>{
            if(p.op==="verified")version=p.version
            else if(p.message)failure=p.message
        })
        process.output.connect(text=>report(id,text))
        process.exited.connect(error=>{
            checks.delete(id)
            busyIds=Array.from(checks.keys())
            if(quitting)return
            if(refresh && studio.editing && owner===(studio.access?.user||"") && stamp!==binding()){
                reloads.set(id,refresh)
                reloadTimer.restart()
                return
            }
            if(!studio.editing || owner!==(studio.access?.user||"") || stamp!==binding())failure="账号或现场配置已变化，请重新检查工程"
            if(refresh && version && version!==refresh.version)failure="扩展版本已改变，需工程师手动检查启动"
            if(w && (w.stopped || workers.get(id)!==w))failure="工程已停止，操作已取消"
            if(!version || error || failure){
                const reason=failure||error||"请在 VS 生成工程后重试"
                if(!w)setStatus(id,"失败")
                audit(id,"校验",reason,true)
                report(id,reason+(w && !w.stopped && workers.get(id)===w?"，原版本继续运行":""),"ERR")
                reply(ticket,{error:reason})
                return
            }
            const deployment={version,binding:stamp}
            const message=(version===deployments[id]?.version?"复用版本 ":"已校验 VS 生成版本 ")+version.slice(0,12)
            audit(id,"校验",message)
            report(id,message)
            if(mode==="debug")return start(index,"","调试 · "+owner,deployment,ticket)
            if(w){
                // Keep the active version and its authorization until a clean stop.
                w.restart={ticket,owner,deployment}
                stop(id,"重启 · "+owner)
                return
            }
            commitVersion(index,deployment)
            start(index,"",(refresh?"运行时目录重新校验":ticket?"VS Code":"开发者启动")+" · "+owner,null,ticket)
        })
        router.inspect(process,studio.disk.root()+"/"+id,studio.disk.runtime())
    }
    function operatorToggle(index){
        if(quitting || workspace.transientPreview || studio.loadFailed || (studio.access && !studio.access.canOperate))return
        const id=studio.projects[index].id, w=workers.get(id)
        const approved=studio.info(index).approved
        if(!approved || approved!==(w?w.hash:hashFor(index))) {
            audit(id,"权限","授权已失效，请开发者重新审核",true)
            return
        }
        const operator=studio.access?.user?" · "+studio.access.user:""
        if(w)stop(id,"现场停止"+operator)
        else start(index,approved,"现场启动"+operator)
    }
    function source(id) {
        const index=studio.projects.findIndex(p=>p.id===id)
        return {id,extensionId:id,name:"扩展 · "+studio.info(index).name+" ("+id+")"}
    }
    function audit(id,kind,text,failed=false){
        workspace.journal.record(source(id),kind,text,failed)
    }
    function start(index,expected="",actor="",debugBuild=null,ticket=0) {
        const id=studio.projects[index].id
        if(workers.has(id)||checks.has(id)||quitting||studio.loadFailed||workspace.transientPreview)return
        if(!expected&&!studio.editing)return
        const devices=Code.snapshot(studio),schema=Code.schema(devices)
        const deployment=debugBuild||deployments[id]
        const hash=debugBuild?"":hashFor(index)
        if(!deployment || (!debugBuild && !hash) || (expected && expected!==hash)) {
            setStatus(id,"失败")
            audit(id,"启动","SDK、运行版本或现场绑定已变化，请在 VS 重新生成并授权",true)
            report(id,"请先检查 SDK 和现场绑定并在 VS 重新生成。","WRN")
            setPlan(id,"")
            reply(ticket,{error:"请先检查绑定并在 VS 重新生成"})
            return
        }
        const process=router.reserve(id,false)
        if(!process)return reply(ticket,{error:"工程已在运行"})
        const w={id,process,hash,schema,lines:lineBinding(),version:deployment.version,holds:new Map(),
            ticket,debug:!!debugBuild,stopped:false,actor:actor||(expected?"自动启动":"开发者启动")}
        audit(id,"启动",w.actor+" · "+deployment.version.slice(0,12))
        workers.set(id,w)
        setStatus(id,debugBuild?"等待调试":"启动中")
        report(id,"加载 "+deployment.version.slice(0,12))
        process.packet.connect(p=>receive(w,p))
        process.output.connect(text=>report(id,text))
        process.exited.connect(error=>{
            if(w.debug && w.since && (error==="宿主已退出，退出码 -1" || error==="宿主已退出，退出码 0")){
                audit(id,"调试","调试会话结束")
                error=""
            }
            reply(w.ticket,{error:error||"启动已取消"})
            workers.delete(id)
            release(w)
            setStatus(id,error?"失败":idle(id))
            if(!quitting){
                audit(id,error?"异常":"停止",error||"工程已停止",!!error)
                if(error && !w.debug) setPlan(id,"")
                report(id,error||"已停止",error?"ERR":"INF")
                broadcast({op:"running",ids:running()})
            }
            if(w.refresh && !error && !quitting){
                reloads.set(id,w.refresh)
                reloadTimer.restart()
            } else if(w.restart){
                const {ticket,owner,deployment}=w.restart
                if(error || quitting || !studio.editing || (studio.access?.user||"")!==owner || deployment.binding!==binding())
                    reply(ticket,{error:error||"重启已取消"})
                else {
                    commitVersion(index,deployment)
                    start(index,"","重启 · "+owner,null,ticket)
                }
            }
        })
        router.start(process,{runtime:studio.disk.runtime(),debug:w.debug,devices,lines:Code.runtimeLines(workspace.lineRecords),
                     running:running(),directory:studio.path.replace(/[\\/][^\\/]+$/,"")},deployment,binding(),expected,studio.editing)
    }
    function restart(index,ticket=0) { loadGenerated(index,"restart",ticket) }
    function stop(id,reason="开发者停止") {
        const w=workers.get(id)
        if(!w || w.stopped)return
        if(!quitting && w.holds.size){
            report(id,"现场任务尚未完成，请等待任务结束再停止","WRN")
            return
        }
        audit(id,"停止",quitting?"工作台退出":reason)
        w.stopped=true
        setStatus(id,"停止中")
        if(!w.debug)setPlan(id,"")
        release(w)
        w.process.stop()
        broadcast({op:"running",ids:running()})
    }
    function shutdown() {
        quitting=true
        studio.resetMonitor()
        workers.forEach(w=>stop(w.id))
        checks.forEach(p=>p.stop())
    }
    function receive(w,p) {
        if(p.op==="log"){
            report(w.id,String(p.message),p.level)
            if(p.business) audit(w.id,"业务",p.message,p.level==="ERR")
            return
        }
        if(w.stopped || quitting || workspace.stopping)return
        if(p.op==="holdConfiguration"){
            w.holds.set(p.id,p.description)
            if(p.lineId && p.parameterId)workspace.workflow.parameterTasks=workspace.workflow.parameterTasks.concat(
                [{project:w.id,id:p.id,line:p.lineId,param:p.parameterId}])
            return
        }
        if(p.op==="releaseConfiguration"){
            w.holds.delete(p.id)
            workspace.workflow.parameterTasks=workspace.workflow.parameterTasks.filter(t=>t.project!==w.id || t.id!==p.id)
            return
        }
        if(bridge.receive(w,p))return
        if(p.op==="attach" && w.debug){
            w.pid=p.pid
            reply(w.ticket,{pid:p.pid})
            w.ticket=0
        } else if(p.op==="started"){
            w.runtimeCatalog=!!p.runtimeCatalog
            try { workspace.hooks.sync(w) }
            catch(e) { report(w.id,String(e),"ERR");stop(w.id,"Hook 注册失败");return }
            router.started(w.process)
            w.since=Qt.formatDateTime(new Date(),"MM-dd HH:mm:ss")
            setStatus(w.id,"运行中")
            audit(w.id,"启动",w.actor+" · 已运行")
            if(!w.debug)setPlan(w.id,w.hash)
            reply(w.ticket,{running:true})
            w.ticket=0
            report(w.id,"工程已启动")
            broadcast({op:"running",ids:running()})
        } else if(p.op==="event") {
            audit(w.id,"事件","发布 "+p.topic)
            const targets=[]
            if(studio.editing)workers.forEach(target=>{if(!target.stopped)targets.push(target.id)})
            p.trace=targets.length?history.capture(w.id,p,targets):0
            broadcast(p)
        } else if(p.op==="eventReport") {
            if(studio.editing)history.report(w.id,p)
        } else if(p.op==="request") {
            const b=p.body
            const row=vars.rowFor(b.key)
            const device=live.device(row) || workspace.devicesData.find(d=>d.id===b.id)
            const labels={read:"读取",write:"写入",connect:"连接请求",disconnect:"断开请求",add:"创建设备",rawStart:"打开收发",rawStop:"停止收发",rawSend:"发送报文"}
            const target=[device?.name||b.config?.Name,row?.name,row?.address].filter(Boolean).join(" · ")
            let handled=false
            const started=Date.now()
            const reply=(error="",value="",code="")=>{
                const timestamp=Date.now()
                if(error && !code)code=String(error).includes("超时")?"Timeout":"Transport"
                if(b.op!=="write" || (error && !handled))
                    audit(w.id,labels[b.op]||"操作",target+" · "+(error|| (b.op==="read"?"读数 "+value:"成功")),!!error)
                if(!w.stopped && workers.get(w.id)===w)
                    w.process.send({op:"reply",ticket:p.ticket,operation:b.op,deviceId:device?.id||b.id||(b.op==="add"?value:""),
                        key:b.key||"",address:row?.address||"",timestamp,elapsed:Math.max(0,timestamp-started),
                        code,error:String(error||""),value:String(value??"")})
            }
            if(p.hook && !workspace.hooks.lease(w,p.hook))return reply("Hook 调用已结束","","Rejected")
            try { request(w,p.body,reply,()=>{handled=true},p.hook) } catch(e) {reply(String(e),"","Internal")}
        }
    }
    function request(w,b,reply,recorded,route) {
        const devices=workspace.devicesData
        if(b.op==="add") {
            const c=b.config, runtime=workspace.runtime
            if(!c.Name?.trim()||!c.Endpoint?.trim()||!runtime?.supportedProtocols.includes(c.Protocol))
                return reply("请填写名称、有效协议与端点","","InvalidConfig")
            const id="cs-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2,10)
            const record={id,name:c.Name.trim(),protocol:c.Protocol,endpoint:c.Endpoint.trim(),
                order:c.Order,station:String(c.Station),autoConnect:false}
            const problem=workspace.updateDevices(devices.concat([record]))
            if(!problem) syncConfig()
            return reply(problem,problem?"":id,problem?"InvalidConfig":"")
        }
        if(b.op==="connect"||b.op==="disconnect"){
            const i=devices.findIndex(d=>d.id===b.id)
            if(i<0)return reply("设备已移除","","NotFound")
            const problem=workspace.connection(i,b.op==="connect")
            return reply(problem,"",problem?"Rejected":"")
        }
        const row=vars.rowFor(b.key)
        if(!row)return reply("变量不存在","","NotFound")
        if(!live.device(row)?.online)return reply("设备离线","","Offline")
        if(row.access==="RAW")return raw(w,row,b,reply)
        if(b.op!=="read" && b.op!=="write")return reply("操作无效","","InvalidOperation")
        if(live.rawBusy(live.device(row).id))return reply("通道正在收发自由协议报文","","ChannelBusy")
        const write=b.op==="write"
        if(write && row.access==="RO" || !write && row.access==="WO")return reply("变量权限不允许此操作","","AccessDenied")
        const done=(error,readValue)=>{
            if(write)recorded()
            reply(error,error?"":write?(done.value??b.value):readValue,done.problem?.code)
        }
        done.valid=()=>!w.stopped && workers.get(w.id)===w && (!route || workspace.hooks.lease(w,route))
        done.rejected=(code,message)=>{done.problem={code,message}}
        const ok=write?vars.requestCommand(b.key,b.value,0,done,source(w.id)):live.readOnce(row,done)
        if(!ok)reply(done.problem?.message||"读写被拒绝，请检查设备状态","",done.problem?.code||"Rejected")
    }
    function release(w) {
        if(w.holds.size)workspace.workflow.parameterTasks=workspace.workflow.parameterTasks.filter(t=>t.project!==w.id)
        history.release(w.id)
        router.release(w.process)
        bridge.release(w)
        for(const channel of Array.from(live.rawChannels.values()))
            if(channel.client?.owner===w)live.endRaw(channel)
    }
    function raw(w,row,b,reply) {
        const id=live.device(row).id
        if(b.op==="rawStart"){
            if(live.rawBusy(id))return reply("设备或共享串口已被占用","","ChannelBusy")
            if(!live.beginRaw(row,{owner:w,pending:{op:b.op,reply}}))
                reply("无法打开通道，请检查设备状态和脉冲复位","","Rejected")
            return
        }
        if(b.op!=="rawStop" && b.op!=="rawSend")
            return reply("自由协议请使用 FrameReceived 和 SendAsync","","InvalidOperation")
        const channel=live.rawChannels.get(id)
        if(!channel)return reply("通道未打开","","ChannelClosed")
        if(channel.client?.owner!==w || channel.key!==row.key || channel.client.pending || channel.phase!=="active")
            return reply("通道被占用或正在处理其他请求","","ChannelBusy")
        if(b.op==="rawSend" && b.expiresAt && Date.now()>=b.expiresAt)
            return reply("请求已超时，未发送","","RequestExpired")
        channel.client.pending={op:b.op,reply}
        if(b.op==="rawStop")live.endRaw(channel)
        else {
            // Local correlation only. A device sequence number still belongs in the protocol.
            channel.client.requestTag=b.requestTag||""
            live.sendRaw(b.text,b.hex,channel)
        }
    }
    function syncConfig() {
        studio.refreshSoon()
        if(reloads.size)reloadTimer.restart()
        if(!workers.size || quitting)return
        const devices=Code.snapshot(studio)
        const schema=Code.schema(devices)
        workers.forEach(w=>{
            if(w.stopped)return
            if((w.runtimeCatalog && w.schema.length!==schema.length) ||
               w.schema.some((d,i)=>JSON.stringify(d)!==JSON.stringify(schema[i]))) {
                report(w.id,w.runtimeCatalog?"设备绑定已改变，等待重新校验":"绑定已改变，已停止，请重新检查工程。","WRN")
                rebind(w,"绑定已改变，自动停止")
            } else {
                w.schema=schema
            }
        })
        router.updateDevices(devices)
    }
    readonly property Connections sessionEvents:Connections {
        target:engine.workspace
        function onLineRecordsChanged(){
            engine.studio.refreshSoon()
            if(engine.reloads.size)engine.reloadTimer.restart()
            const lines=engine.lineBinding()
            engine.workers.forEach(w=>{
                if(!w.stopped && w.lines!==lines)engine.rebind(w,"产线绑定已改变，请重新检查工程")
            })
        }
        function onDevicesDataChanged(){engine.syncConfig()}
        function onStoppingChanged(){if(engine.workspace.stopping)engine.shutdown()}
    }
    readonly property Connections configEvents:Connections {
        target:engine.vars.store
        function onLayoutChanged(){engine.syncConfig()}
    }
    readonly property Connections fieldEvents:Connections {
        target:engine.live
        function onChannelFrame(channel,text,hex){
            const row=engine.vars.rowFor(channel.key)
            if(channel.client)engine.audit(channel.client.owner.id,"接收报文",row.name+" · "+text)
            engine.router.frame(channel.key,text,hex,row.value,channel.client?.requestTag||"")
        }
        function onChannelState(channel,active,error){
            const client=channel.client
            if(!client)return
            const pending=client.pending
            if(pending && (!active || pending.op==="rawStart")){
                client.pending=null
                if(!active && pending.op!=="rawStop" && !error)pending.reply("通道已关闭","","ChannelClosed")
                else pending.reply(error)
            } else if(!active && !client.owner.stopped) {
                client.owner.process.send({op:"channelError",key:channel.key,error:error||"通道已关闭",
                                           requestTag:client.requestTag||"",timestamp:Date.now()})
            }
        }
        function onChannelSent(channel,count,error){
            const pending=channel.client.pending
            if(pending?.op!=="rawSend")return
            channel.client.pending=null
            pending.reply(error,String(count))
        }
    }
}
