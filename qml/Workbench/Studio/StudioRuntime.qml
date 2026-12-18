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
    readonly property ExtensionProcess compiler: ExtensionProcess {
        onPacket: p=>{
            if(p.op==="navigation"){
                engine.navigationReady(p.ticket,p.result || null,p.error || "")
            } else if(p.op==="completion"){
                engine.busy=false
                if(p.error) engine.studio.log("补全",p.error)
                else if(p.ticket===engine.ticket) engine.completions(p.ticket,p.items)
                if(engine.waiting) engine.flush()
            } else if(p.message) engine.studio.log("补全",p.message)
        }
        onOutput: text=>engine.studio.log("补全",text)
        onExited: error=>{
            engine.busy=false
            engine.waiting=null
            engine.disabled=true
            engine.navigationReady(engine.navigationTicket,null,error || "代码服务已停止")
            if(error) engine.studio.log("补全",error)
        }
    }
    signal completions(int serial,var items)
    signal navigationReady(int serial,var result,string error)
    property int navigationTicket:0
    signal plansChangedByUser()
    property int ticket:0
    property var waiting:null
    property bool launched:false
    property bool disabled:false
    property bool busy:false
    // Keep the generated API stable while editing. Live readings never enter the compiler.
    property string generated:""
    readonly property Connections projectsChanged:Connections {
        target:engine.studio
        function onProjectsChanged(){engine.generated=""}
    }
    function prepareEditor(file) {
        if(disabled || quitting || !file) return false
        if(!launched) {launched=true;compiler.launch(true,{})}
        if(!generated)generated=Code.generate(Code.snapshot(studio),studio.projects)
        return true
    }
    function navigate(file,position,action,replacement) {
        if(!prepareEditor(file))return -1
        const book=studio.book
        const sources=Code.files(studio,file.project,generated,true).filter(e=>!e.folder)
        const request={action,position,replacement,ticket:++navigationTicket,file:Code.filePath(book,file.key),
            sources}
        if(action==="events"){
            request.groups=studio.projects.map(()=>[])
            for(const n of book.nodes)if(!n.folder)
                request.groups[n.project].push({key:n.key,path:Code.filePath(book,n.key),source:book.sources[n.key]})
        }
        compiler.send(request)
        return navigationTicket
    }
    function complete(file,position,prefix) {
        if(!prepareEditor(file))return -1
        waiting={ticket:++ticket,file:Code.filePath(studio.book,file.key),position,prefix,
            sources:Code.files(studio,file.project,generated).filter(e=>!e.folder)}
        if(!busy) flush()
        return ticket
    }
    function flush() {
        busy=true
        compiler.send(waiting)
        waiting=null
    }
    function status(id) {return Object.prototype.hasOwnProperty.call(states,id)?states[id]:"未启用"}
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
        if(level==="ERR"){studio.showHelp=false;studio.showOutput=true}
    }
    function setPlan(id,hash) {
        if(quitting) return
        const next=Object.assign({},plans)
        if(hash) next[id]=hash
        else delete next[id]
        plans=next
        plansChangedByUser()
    }
    function build(index) {
        const id=studio.projects[index].id
        const devices=Code.snapshot(studio)
        const sources=Code.files(studio,index,Code.generate(devices,studio.projects)).filter(e=>!e.folder)
        const schema=Code.schema(devices)
        // The last source is regenerated. Creating another extension must not revoke this one.
        return {devices,sources,schema,hash:compiler.fingerprint({id,sources:sources.slice(0,-1),schema})}
    }
    function hashFor(index){return build(index).hash}
    function operatorToggle(index){
        if(quitting || workspace.transientPreview || studio.loadFailed || (studio.access && !studio.access.canOperate))return
        const id=studio.projects[index].id, w=workers.get(id)
        const approved=studio.info(index).approved
        if(!approved || approved!==(w?w.hash:hashFor(index))) {
            audit(id,"权限","授权已失效，请开发者重新审核",true)
            return
        }
        const operator=studio.access?.user?" · "+studio.access.user:""
        if(w)stop(id,"现场停用"+operator)
        else start(index,approved,"现场启动"+operator)
    }
    function source(id) {
        const index=studio.projects.findIndex(p=>p.id===id)
        return {id,name:"扩展 · "+studio.info(index).name+" ("+id+")"}
    }
    function audit(id,kind,text,failed=false){
        workspace.journal.record(source(id),kind,text,failed)
    }
    function start(index,expected="",actor="") {
        const id=studio.projects[index].id
        if(workers.has(id)||quitting||studio.loadFailed||workspace.transientPreview)return
        if(!expected&&!studio.editing)return
        const {devices,sources,schema,hash}=build(index)
        if(expected && expected!==hash) {
            setStatus(id,"失败")
            audit(id,"启动","源码或设备配置已改变，未自动运行",true)
            report(id,"源码或设备配置已变化，未自动运行，请检查后重新启用。","WRN")
            setPlan(id,"")
            return
        }
        const process=factory.createObject(engine)
        const w={id,process,hash,schema,stopped:false,actor:actor||(expected?"自动启动":"开发者启动")}
        audit(id,"启动",w.actor+" · 编译中")
        workers.set(id,w)
        setStatus(id,"编译中")
        report(id,"正在编译 "+(sources.length-1)+" 个源文件")
        process.packet.connect(p=>receive(w,p))
        process.output.connect(text=>report(id,text))
        process.exited.connect(error=>{
            workers.delete(id)
            release(w)
            setStatus(id,error?"失败":"未启用")
            if(!quitting){
                audit(id,error?"异常":"停止",error||"工程已停止",!!error)
                if(error) setPlan(id,"")
                report(id,error||"已停用",error?"ERR":"INF")
                broadcast({op:"running",ids:running()})
            }
            process.destroy()
        })
        process.launch(false,{id,sources,devices,running:running(),directory:studio.path.replace(/[\\/][^\\/]+$/,"")})
    }
    function stop(id,reason="开发者停用") {
        const w=workers.get(id)
        if(!w || w.stopped)return
        audit(id,"停止",quitting?"工作台退出":reason)
        w.stopped=true
        setStatus(id,"停止中")
        setPlan(id,"")
        release(w)
        w.process.stop()
        broadcast({op:"running",ids:running()})
    }
    function shutdown() {
        quitting=true
        workers.forEach(w=>stop(w.id))
        if(launched)compiler.stop()
    }
    function receive(w,p) {
        if(p.op==="log"){
            report(w.id,String(p.message),p.level)
            if(p.business) audit(w.id,"业务",p.message,p.level==="ERR")
            return
        }
        if(w.stopped || quitting || workspace.stopping)return
        if(p.op==="started"){
            w.since=Qt.formatDateTime(new Date(),"MM-dd HH:mm:ss")
            setStatus(w.id,"运行中")
            audit(w.id,"启动",w.actor+" · 已运行")
            setPlan(w.id,w.hash)
            report(w.id,"编译成功，工程已启动")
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
        generated=""
        if(!workers.size || quitting)return
        const devices=Code.snapshot(studio)
        const schema=Code.schema(devices)
        workers.forEach(w=>{
            if(w.stopped)return
            if(w.schema.some((d,i)=>JSON.stringify(d)!==JSON.stringify(schema[i]))) {
                report(w.id,"绑定已改变，已停用，请重新检查工程。","WRN")
                stop(w.id,"绑定已改变，自动停用")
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
