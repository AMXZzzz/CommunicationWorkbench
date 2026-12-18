import QtQml
import Workbench.Models
import "BindingCatalog.js" as Bindings

QtObject {
    id: session
    required property var store
    property var runtime: null
    property var journal:null
    property var devices: []
    readonly property var onlineDevices: devices.filter(d=>d.online && d.id)
    property int serial: 0
    property var lanes: new Map()
    property int pollGeneration: 0
    property bool stopping: false
    property var terminal: null
    property double lastAgeTick: 0
    signal notice(string message)
    // Log-only messages: background polling failures and recoveries, once per state change.
    signal logged(string message, string level)
    signal terminalState(bool active, bool pending, string message, bool failed)
    signal terminalFrame(string text, string hex)
    signal terminalBytes(double count)
    signal terminalPreview(string text,string hex)
    signal terminalSent(int count, string error)
    signal readingApplied(string key,string value,bool failed)

    function device(row) {
        if(!row || row.device<0)return null
        const target=devices[row.device]
        if(!target || (row.deviceId && row.deviceId!==String(target.id)))return null
        return target
    }
    function routeSignature(d) { return Bindings.routeSignature(d) }
    function wireSignature(row) { return Bindings.signalSignature(device(row),row) }
    function lane(id) {
        if(!lanes.has(id))lanes.set(id,{active:null,queue:[]})
        return lanes.get(id)
    }
    function sameChannel(first,second) {
        return first===second || (typeof runtime.sharesTransport==="function" && runtime.sharesTransport(first,second))
    }
    function report(job,error) {
        if(!job)return
        if(job.op==="write" && journal) {
            const value=job.pulseMs?"脉冲 "+job.pulseMs+" ms，复位 0":String(job.input)
            const result=error?"失败 · "+error:"已确认"
            journal.record(job.source,"写入",job.deviceName+" · "+job.label+" ← "+value+" · "+result,!!error,job.signature,value)
        }
        if(job.receipt) {const cb=job.receipt;job.receipt=null;cb(error||"")}
        if(job.waiters?.length) {
            const list=job.waiters;job.waiters=[]
            for(const cb of list) if(cb) cb(error||"")
        }
    }
    function request(row, op, value, quiet, pulseMs, receipt, source) {
        if(stopping)return false
        const d=device(row)
        if(row.kind!=="自由协议" && !String(row.address||"").trim()){if(!quiet)notice("请先在变量配置中填写设备地址");return false}
        if(!runtime || !d || !d.online || row.kind==="自由协议" || (op==="read" ? row.access==="WO" : row.access==="RO")){
            if(!quiet)notice("设备离线或变量权限不允许该操作")
            return false
        }
        if(terminal && sameChannel(terminal.id,d.id)){if(!quiet)notice("自由协议收发期间，常规读写暂停");return false}
        const l=lane(d.id)
        const signature=wireSignature(row)
        if(op==="read") {
            // A write to any key can change an overlapping register or trigger a PLC action.
            const tail=l.queue.length ? l.queue[l.queue.length-1] : l.active
            const existing=tail && tail.op==="read" && !tail.invalid && tail.signature===signature ? tail : null
            if(existing) {
                // Coalesce identical concurrent read requests into the single in-flight/queued wire frame.
                if(!existing.waiters)existing.waiters=[]
                if(receipt)existing.waiters.push(receipt)
                if(!quiet)existing.quiet=false
                return true
            }
        }
        if(l.queue.length>=64){if(!quiet)notice(row.name+" · 设备队列已满，请稍后重试");return false}
        if(op==="write" && (l.active?.pulseMs>0 && l.active.key===row.key || l.queue.some(q=>q.key===row.key && q.pulseMs>0))){
            if(!quiet)notice(row.name+" · 上一次脉冲尚未完成")
            return false
        }
        const job={key:row.key,label:row.name+" / "+row.address,signature:signature,op:op,input:value,quiet:quiet,pulseMs:pulseMs||0,receipt:receipt}
        if(op==="write"){
            job.source=source||{name:"本机手动"}
            job.deviceName=d.name
        }
        l.queue.push(job)
        dispatch(d,l)
        return true
    }
    function dispatch(d,l) {
        if(!runtime || !d.online || l.active)return
        if(terminal && terminal.id===d.id && l.queue.length===0){
            if(terminal.phase==="waiting"){
                const raw=store.lookup(terminal.key)
                if(!raw || wireSignature(raw)!==terminal.signature){endRaw();return}
                terminal.phase="starting"
                terminal.framing=JSON.stringify([raw.rxStart,raw.rxEnd,raw.txStart,raw.txEnd,raw.split!==false])
                runtime.startRaw(d.id,terminal.token,raw.split===false ? Object.assign({},raw,{rxStart:"",rxEnd:""}) : raw)
            }
            return
        }
        while(l.queue.length) {
            const q=l.queue.shift(),row=store.lookup(q.key)
            if(!row || q.signature!==wireSignature(row) || (q.receipt?.valid && !q.receipt.valid())){
                report(q,"已撤销或点位已改变");if(q.op==="write")notice("已取消待发写入");continue
            }
            q.token="var/"+(++serial); l.active=q
            if(q.op==="read")runtime.readVariable(d.id,q.token,row)
            else if(q.pulseMs>0)runtime.pulseVariable(d.id,q.token,row,q.input,q.pulseMs)
            else runtime.writeVariable(d.id,q.token,row,q.input)
            return
        }
    }
    function processResult(id, token, operation, value, error) {
        const l=lanes.get(id)
        if(!runtime || !l || !l.active || l.active.token!==token || l.active.op!==operation)return
        const q=l.active
        l.active=null
        const row=store.lookup(q.key), d=device(row)
        if(q.pulseMs>0)notice(q.label+" · "+(error||"脉冲复位已确认"))
        if(!q.invalid && row && d && d.online && q.signature===wireSignature(row)) {
            if(q.op==="read")applyReading(row,value,error,Date.now(),q.quiet)
            if(!q.quiet && !q.pulseMs)notice(error ? row.name+" · "+error : row.name+(q.op==="write" ? " · 已写入" : " · 已读取"))
        }
        if(q.op==="write" && !q.pulseMs && !q.quiet && (q.invalid || !row || !d || !d.online || q.signature!==wireSignature(row))){
            notice(q.label+(error?" · 原点位写入失败："+error:" · 原点位写入已确认，当前点表已变更"))
        }
        report(q,error || (q.invalid && !q.pulseMs?"点位已改变":""))
        Qt.callLater(pump)
    }
    function invalidate() {
        lanes.forEach(function(l,id) {
            if(l.active) {
                const row=store.lookup(l.active.key)
                if(!row || wireSignature(row)!==l.active.signature)l.active.invalid=true
            }
            const removed=[]
            l.queue=l.queue.filter(q=>{
                const r=store.lookup(q.key),valid=!!r && wireSignature(r)===q.signature
                if(!valid)removed.push(q)
                return valid
            })
            for(const q of removed){report(q,"点位已改变");if(q.op==="write")notice("点位已改变，已取消待发写入")}
        })
        if(terminal) {
            const r=store.lookup(terminal.key)
            if(!r || wireSignature(r)!==terminal.signature || !device(r)?.online)endRaw()
            else if(terminal.phase==="active" && typeof runtime.updateRawOptions==="function"){
                const config=JSON.stringify([r.rxStart,r.rxEnd,r.txStart,r.txEnd,r.split!==false])
                if(config!==terminal.framing){
                    terminal.framing=config
                    const preview=runtime.updateRawOptions(terminal.id,terminal.token,r)
                    if(preview && preview.hex!==undefined)terminalPreview(preview.text,preview.hex)
                }
            }
        }
    }
    function transitionProblem(id) {
        for(const [deviceId,l] of lanes) {
            if(id && id!==deviceId)continue
            if(l.active?.pulseMs>0)return l.active.label+" · 脉冲复位尚未确认，请等待回执"
            if(l.active?.op==="write" || l.queue.some(q=>q.op==="write"))
                return "仍有写入等待应答，请等待回执"
        }
        return ""
    }
    function cancelLane(id,reason,keepPulse) {
        const l=lanes.get(id)
        if(!l)return
        const retained=keepPulse && l.active?.pulseMs>0
        const pending=l.queue.splice(0)
        if(!retained){
            lanes.delete(id)
            report(l.active,reason)
            if(l.active?.op==="write")notice(reason+(l.active.pulseMs?"，脉冲复位未确认，请核对现场":"，在途写入结果未确认"))
        }
        for(const q of pending)report(q,reason)
        if(pending.some(q=>q.op==="write"))notice(reason+"，队列中的待发写入已取消")
    }
    function reset() {
        if(terminal)endRaw()
        terminal=null
        lanes.forEach((l,id)=>cancelLane(id,"点表或工程已切换",false))
    }
    function linkState(id,state) {
        if(!runtime)return
        if(state==="online"){Qt.callLater(pump);return}
        cancelLane(id,"设备已断开",state==="reconnecting" || state==="connecting")
        if(terminal && terminal.id===id){
            terminal=null;terminalState(false,false,"设备已断开",true)
        }
        store.markDeviceOffline(id)
    }
    function beginRaw(row) {
        const d=device(row)
        if(!runtime || !d?.online || terminal)return false
        for(const [other,l] of lanes){
            if(other!==d.id && sameChannel(other,d.id) && (l.active?.pulseMs>0 || l.queue.some(job=>job.pulseMs>0))){
                notice("同一串口的另一个工站仍有脉冲待复位，请在复位后开始收发")
                return false
            }
        }
        terminal={id:d.id,key:row.key,token:"raw/"+(++serial),signature:wireSignature(row),phase:"waiting"}
        terminalState(false,true,"正在取得设备通道",false)
        dispatch(d,lane(d.id))
        return true
    }
    function endRaw() {
        const active=terminal
        if(!active || active.phase==="stopping")return
        if(active.phase==="waiting" || !runtime) {
            terminal=null;terminalState(false,false,"已停止收发",false)
        } else {
            active.phase="stopping";terminalState(false,true,"正在停止收发",false)
            runtime.stopRaw(active.id,active.token)
        }
    }
    function sendRaw(payload,hex) {
        if(!terminal || terminal.phase!=="active" || !runtime)return
        runtime.sendRaw(terminal.id,terminal.token,payload,hex)
    }
    function isRawReply(id,key) { return !!terminal && terminal.id===id && terminal.token===key }
    function applyReading(row,value,error,now,quiet) {
        if(quiet && !!error!==!!row.error)
            logged(error ? row.name+" / "+row.address+" · 轮询失败："+error : row.name+" / "+row.address+" · 轮询已恢复",error?"WRN":"INF")
        const awaitingRead=!!row.awaitingRead && !!error
        const patch={updated:Qt.formatTime(new Date(now),"HH:mm:ss"),observedAt:now,age:awaitingRead?"等待读取":"0.0s",
            value:String(error||value),error:!!error,stale:awaitingRead,awaitingRead:awaitingRead,lastReadAt:error?0:now}
        if(!error)patch.lastReadValue=String(value)
        store.update(row.key,patch)
        readingApplied(row.key,String(value),!!error)
    }
    function syncPolling(){
        ++pollGeneration
        if(!runtime || !store || typeof runtime.replacePolling!=="function")return
        const plan=[]
        for(const list of store.layout.polling.values())for(const row of list)plan.push(store.configOf(row))
        runtime.replacePolling(plan,pollGeneration)
    }
    onRuntimeChanged:syncPolling()
    Component.onCompleted:syncPolling()
    readonly property Connections layoutEvents:Connections { target:session.store; function onLayoutChanged(){session.syncPolling()} }
    function pump() {
        if(!runtime || !onlineDevices.length)return
        for(const d of onlineDevices){
            const l=lanes.get(d.id)
            if(l)dispatch(d,l)
        }
        const now=Date.now()
        if(now-lastAgeTick<1000)return
        lastAgeTick=now
        store.refreshAges(now, onlineDevices)
    }
    readonly property Timer ageTimer:Timer {interval:1000;repeat:true;running:!!session.runtime;onTriggered:session.pump()}
    readonly property Connections events:Connections {
        target:session.runtime
        ignoreUnknownSignals:true
        function onRawBytesReceived(id,token,size){if(session.isRawReply(id,token))session.terminalBytes(size)}
        function onPulseNotice(id,token,message){
            const q=session.lanes.get(id)?.active
            if(q && q.token===token)session.notice(q.label+" · "+message)
        }
        function onPollResult(id,key,generation,value,error,sampledAt){
            if(generation!==session.pollGeneration)return
            const r=session.store.lookup(key)
            if(!r || r.deviceId!==id || !session.device(r)?.online || !r.poll)return
            session.applyReading(r,value,error,Number(sampledAt),true)
        }
        function onVariableResult(id,token,operation,value,error){session.processResult(id,token,operation,value,error)}
        function onDeviceStateChanged(id,state,message){session.linkState(id,state)}
        function onRawStateChanged(id,token,active,error){
            if(!session.isRawReply(id,token))return
            if(active && session.terminal.phase==="stopping")return
            if(active && !error)session.terminal.phase="active"
            else session.terminal=null
            session.terminalState(active && !error,false,error || (active?"收发中":"已停止收发"),!!error)
            if(active && !error)session.invalidate()
            if(!active)Qt.callLater(session.pump)
        }
        function onRawFrame(id,token,text,hex) {
            if(!session.isRawReply(id,token) || session.terminal.phase!=="active")return
            const row=session.store.lookup(session.terminal.key)
            if(!row || session.wireSignature(row)!==session.terminal.signature)return
            session.store.update(row.key,{value:row.rxHex ? hex : text,observedAt:Date.now(),updated:session.store.clock(),age:"0.0s",error:false,stale:false,awaitingRead:false})
            session.terminalFrame(text,hex)
        }
        function onRawSent(id,token,count,error){
            if(session.isRawReply(id,token) && session.terminal.phase==="active")session.terminalSent(count,error)
        }
    }
}
