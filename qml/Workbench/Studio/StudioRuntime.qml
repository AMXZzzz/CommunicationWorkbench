import QtQuick
import Workbench.Editor
import "Bindings.js" as Code

QtObject {
    id: engine
    required property var studio
    readonly property var workspace: studio.workspace
    readonly property var vars: workspace.variables
    readonly property var live: vars.live
    readonly property var workers: new Map()
    property var states: ({})
    property var plans: ({})
    property bool quitting:false
    property var rawOwner:null
    property var rawPending:null
    readonly property Component factory: Component { ExtensionProcess {} }
    readonly property ExtensionProcess compiler: ExtensionProcess {}
    signal plansChangedByUser()
    property var deployments: ({})
    readonly property var builds: new Map()
    property var busyIds: []
    readonly property var candidates: new Map()
    signal completed(int ticket,var result)
    function reply(ticket,result) { if(ticket) completed(ticket,result) }
    function idle(id) { return deployments[id]?.version ? "已停止" : "未编译" }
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
    function binding() {return compiler.fingerprint({schema:Code.schema(Code.snapshot(studio))})}
    function hashFor(index) {
        const d=deployments[studio.projects[index].id]
        return d && d.binding===binding() ? compiler.fingerprint({version:d.version,binding:d.binding}) : ""
    }
    function commitBuild(index,deployment) {
        const id=studio.projects[index].id
        candidates.delete(id)
        deployments=Object.assign({},deployments,{[id]:deployment})
        const meta=studio.info(index)
        if(meta.approved && meta.approved!==hashFor(index))
            studio.updateInfo(index,Object.assign({},meta,{approved:""}))
        setPlan(id,"")
    }
    function canRequest(id,action) {
        const w=workers.get(id)
        if(action==="stop")return !!w && !w.stopped
        if(builds.has(id))return false
        if(action==="restart" || (action==="compile" && w))
            return !!w?.since && !w.stopped && !w.debug
        return !w && ["compile","start","debug"].includes(action)
    }
    function compile(index,mode="compile",ticket=0) {
        const id=studio.projects[index].id, w=workers.get(id)
        if(!studio.editing || quitting || studio.loadFailed || workspace.transientPreview ||
           !canRequest(id,mode) || !studio.prepare()) {
            reply(ticket,{error:"无法编译，请检查工程状态和权限"})
            return
        }
        const stamp=binding(), debug=mode==="debug", owner=studio.access?.user||""
        const process=factory.createObject(engine)
        builds.set(id,process)
        busyIds=Array.from(builds.keys())
        if(!w)setStatus(id,"编译中")
        audit(id,"编译",({compile:"手动编译",start:"启动检查",restart:"重启检查",debug:"调试"})[mode]+" · "+owner)
        let result=null, failure=""
        process.packet.connect(p=>{
            if(p.op==="built")result=p
            else if(p.message)failure=p.message
        })
        process.output.connect(text=>report(id,text))
        process.exited.connect(error=>{
            builds.delete(id)
            busyIds=Array.from(builds.keys())
            process.destroy()
            if(quitting)return
            if(!studio.editing || owner!==(studio.access?.user||"") || stamp!==binding())failure="账号或设备配置已变化，请重新编译"
            if(w && (w.stopped || workers.get(id)!==w))failure="工程已停止，操作已取消"
            if(!result?.version || error || failure){
                const reason=failure||error||"未生成编译文件"
                if(!w)setStatus(id,"失败")
                audit(id,"编译",reason,true)
                report(id,reason+(w && !w.stopped && workers.get(id)===w?"，原版本继续运行":""),"ERR")
                reply(ticket,{error:reason})
                return
            }
            const {version,sourceHash,reused}=result
            const deployment={version,binding:stamp,sourceHash}
            const message=(reused?"源码未变，复用版本 ":debug?"调试编译成功 ":"编译成功 ")+version.slice(0,12)
            audit(id,"编译",message)
            report(id,message)
            if(debug)return start(index,"","调试 · "+owner,deployment,ticket)
            if(w){
                // A running version keeps its authorization and startup plan until a clean stop.
                candidates.set(id,deployment)
                if(mode==="restart"){
                    w.restart={ticket,owner,deployment}
                    stop(id,"重启 · "+owner)
                    return
                }
                report(id,"当前版本继续运行，重启后应用新编译的代码")
            }else{
                commitBuild(index,deployment)
                if(mode==="start")return start(index,"",(ticket?"VS Code":"开发者启动")+" · "+owner,null,ticket)
                setStatus(id,idle(id))
            }
            reply(ticket,{version})
        })
        const request={id,source:studio.disk.root()+"/"+id,runtime:studio.disk.runtime(),debug}
        const cached=candidates.get(id)||deployments[id]
        if((mode==="start" || mode==="restart") && cached?.sourceHash && cached.binding===stamp){
            request.cachedSource=cached.sourceHash
            request.cachedVersion=cached.version
        }
        process.launch(true,request)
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
        return {id,name:"扩展 · "+studio.info(index).name+" ("+id+")"}
    }
    function audit(id,kind,text,failed=false){
        workspace.journal.record(source(id),kind,text,failed)
    }
    function start(index,expected="",actor="",debugBuild=null,ticket=0) {
        const id=studio.projects[index].id
        if(workers.has(id)||builds.has(id)||quitting||studio.loadFailed||workspace.transientPreview)return
        if(!expected&&!studio.editing)return
        const devices=Code.snapshot(studio),schema=Code.schema(devices)
        const deployment=debugBuild||deployments[id]
        const hash=debugBuild?"":hashFor(index)
        if(!deployment || (!debugBuild && !hash) || (expected && expected!==hash)) {
            setStatus(id,"失败")
            audit(id,"启动","编译版本或绑定已变化，未启动",true)
            report(id,"请先检查绑定并重新编译。","WRN")
            setPlan(id,"")
            reply(ticket,{error:"请先检查绑定并重新编译"})
            return
        }
        const process=factory.createObject(engine)
        const w={id,process,hash,schema,ticket,debug:!!debugBuild,stopped:false,actor:actor||(expected?"自动启动":"开发者启动")}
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
            process.destroy()
            if(w.restart){
                const {ticket,owner,deployment}=w.restart
                if(error || quitting || !studio.editing || (studio.access?.user||"")!==owner || deployment.binding!==binding())
                    reply(ticket,{error:error||"重启已取消"})
                else {
                    commitBuild(index,deployment)
                    start(index,"","重启 · "+owner,null,ticket)
                }
            }
        })
        process.launch(false,{id,version:deployment.version,runtime:studio.disk.runtime(),debug:w.debug,devices,running:running(),directory:studio.path.replace(/[\\/][^\\/]+$/,"")})
    }
    function restart(index,ticket=0) { compile(index,"restart",ticket) }
    function stop(id,reason="开发者停止") {
        const w=workers.get(id)
        if(!w || w.stopped)return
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
        workers.forEach(w=>stop(w.id))
        builds.forEach(p=>p.stop())
    }
    function receive(w,p) {
        if(p.op==="log"){
            report(w.id,String(p.message),p.level)
            if(p.business) audit(w.id,"业务",p.message,p.level==="ERR")
            return
        }
        if(w.stopped || quitting || workspace.stopping)return
        if(p.op==="attach" && w.debug){
            w.pid=p.pid
            reply(w.ticket,{pid:p.pid})
            w.ticket=0
        } else if(p.op==="started"){
            w.since=Qt.formatDateTime(new Date(),"MM-dd HH:mm:ss")
            setStatus(w.id,"运行中")
            audit(w.id,"启动",w.actor+" · 已运行")
            if(!w.debug)setPlan(w.id,w.hash)
            reply(w.ticket,{running:true})
            w.ticket=0
            report(w.id,"工程已启动")
            broadcast({op:"running",ids:running()})
        } else if(p.op==="event") {audit(w.id,"事件","发布 "+p.topic);broadcast(p)}
        else if(p.op==="request") {
            const b=p.body
            const row=vars.rowFor(b.key)
            const device=live.device(row) || workspace.devicesData.find(d=>d.id===b.id)
            const labels={read:"读取",write:"写入",connect:"连接请求",disconnect:"断开请求",add:"创建设备",rawStart:"打开收发",rawStop:"停止收发",rawSend:"发送报文"}
            const target=[device?.name||b.config?.Name,row?.name,row?.address].filter(Boolean).join(" · ")
            let handled=false
            const reply=(error="",value="")=>{
                if(b.op!=="write" || (error && !handled))
                    audit(w.id,labels[b.op]||"操作",target+" · "+(error|| (b.op==="read"?"读数 "+value:"成功")),!!error)
                if(!w.stopped && workers.get(w.id)===w)
                    w.process.send({op:"reply",ticket:p.ticket,error:String(error||""),value:String(value??"")})
            }
            try { request(w,p.body,reply,()=>{handled=true}) } catch(e) {reply(String(e))}
        }
    }
    function request(w,b,reply,recorded) {
        const devices=workspace.devicesData
        if(b.op==="add") {
            const c=b.config, runtime=workspace.runtime
            if(!c.Name?.trim()||!c.Endpoint?.trim()||!runtime?.supportedProtocols.includes(c.Protocol))
                return reply("请填写名称、有效协议与端点")
            const id="cs-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2,10)
            const record={id,name:c.Name.trim(),protocol:c.Protocol,endpoint:c.Endpoint.trim(),
                order:c.Order,station:String(c.Station),autoConnect:false}
            const problem=workspace.updateDevices(devices.concat([record]))
            if(!problem) syncConfig()
            return reply(problem,id)
        }
        if(b.op==="connect"||b.op==="disconnect"){
            const i=devices.findIndex(d=>d.id===b.id)
            return reply(i<0?"设备已移除":workspace.connection(i,b.op==="connect"))
        }
        const row=vars.rowFor(b.key)
        if(!row || !live.device(row)?.online) return reply("变量不存在或设备离线")
        if(row.access==="RAW")return raw(w,row,b,reply)
        if(b.op!=="read" && b.op!=="write")return reply("操作无效")
        const write=b.op==="write"
        if(write && row.access==="RO" || !write && row.access==="WO")return reply("变量权限不允许此操作")
        const done=error=>{
            if(write)recorded()
            reply(error,write?"":vars.rowFor(b.key)?.lastReadValue)
        }
        done.valid=()=>!w.stopped && workers.get(w.id)===w
        const ok=write?vars.requestCommand(b.key,b.value,0,done,source(w.id)):vars.remoteRead(b.key,done)
        if(!ok)reply("读写被拒绝，请检查值、设备状态和队列")
    }
    function release(w) {
        if(rawOwner!==w)return
        rawOwner=null
        rawPending=null
        live.endRaw()
    }
    function raw(w,row,b,reply) {
        if(b.op==="rawStart" && !live.terminal && !rawOwner) {
            rawOwner=w;rawPending={op:b.op,reply}
            if(!live.beginRaw(row)){rawOwner=null;rawPending=null;reply("无法打开通道")}
            return
        }
        if(w!==rawOwner || live.terminal?.key!==row.key || rawPending) return reply("通道未打开或被占用")
        if(b.op==="rawStop"){release(w);return reply()}
        if(b.op!=="rawSend"||live.terminal.phase!=="active")return reply("通道未就绪")
        rawPending={op:b.op,reply}
        live.sendRaw(b.text,b.hex)
    }
    function syncConfig() {
        studio.refreshSoon()
        if(!workers.size || quitting)return
        const devices=Code.snapshot(studio)
        const schema=Code.schema(devices)
        workers.forEach(w=>{
            if(w.stopped)return
            if(w.schema.some((d,i)=>JSON.stringify(d)!==JSON.stringify(schema[i]))) {
                report(w.id,"绑定已改变，已停止，请重新检查工程。","WRN")
                stop(w.id,"绑定已改变，自动停止")
            } else {
                w.schema=schema
                w.process.send({op:"devices",devices})
            }
        })
    }
    readonly property Connections sessionEvents:Connections {
        target:engine.workspace
        function onDevicesDataChanged(){engine.syncConfig()}
        function onStoppingChanged(){if(engine.workspace.stopping)engine.shutdown()}
    }
    readonly property Connections configEvents:Connections {
        target:engine.vars.store
        function onLayoutChanged(){engine.syncConfig()}
    }
    readonly property Connections fieldEvents:Connections {
        target:engine.live
        function onReadingApplied(key,value,failed){
            if(engine.workers.size)engine.broadcast({op:"reading",key,value:failed?null:value})
        }
        function onTerminalFrame(text,hex){
            const t=engine.live.terminal
            if(t){
                if(engine.rawOwner)engine.audit(engine.rawOwner.id,"接收报文",engine.vars.rowFor(t.key)?.name+" · "+text)
                engine.broadcast({op:"reading",key:t.key,value:engine.vars.rowFor(t.key)?.value})
                engine.broadcast({op:"frame",key:t.key,text})
            }
        }
        function onTerminalState(active,pending,message,failed){
            if(pending)return
            if(engine.rawPending && (!active || engine.rawPending.op==="rawStart")){
                engine.rawPending.reply(active&&!failed?"":message)
                engine.rawPending=null
            }
            if(!active)engine.rawOwner=null
        }
        function onTerminalSent(count,error){
            if(engine.rawPending?.op==="rawSend"){engine.rawPending.reply(error,String(count));engine.rawPending=null}
        }
    }
}
