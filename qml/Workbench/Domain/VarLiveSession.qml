import QtQuick
import Workbench.Models

Item {
    id: session
    required property var store
    property var runtime: null
    property var devices: []
    readonly property var onlineDevices: devices.filter(d=>d.online && d.id)
    property int serial: 0
    property var lanes: new Map()
    property var due: new Map()
    property var terminal: null
    // Pulses whose reset was lost to an abnormal link drop; replayed once auto-reconnect succeeds.
    property var orphans: new Map()
    property double lastAgeTick: 0
    signal notice(string message)
    // Log-only messages: background polling failures and recoveries, once per state change.
    signal logged(string message, string level)
    signal terminalState(bool active, bool pending, string message, bool failed)
    signal terminalFrame(string text, string hex)
    signal terminalBytes(double count)
    signal terminalPreview(string text,string hex)
    signal terminalSent(int count, string error)

    function device(row) {
        if(!row || row.device<0)return null
        const target=devices[row.device]
        if(!target || (row.deviceId && row.deviceId!==String(target.id)))return null
        return target
    }
    function routeSignature(d) {
        return JSON.stringify([d.id,d.protocol,d.transport,d.endpoint,d.station,d.order,d.rack,d.slot,d.host,d.port,d.addressMode,d.baudRate,d.dataBits,d.parity,d.stopBits])
    }
    function wireSignature(row) {
        const d=device(row)
        return !d ? "" : JSON.stringify([routeSignature(d),row.address,row.kind,row.byteLength || 2,row.decimals || 0,row.access])
    }
    function lane(id) {
        if(!lanes.has(id))lanes.set(id,{active:null,queue:[],pulse:null})
        return lanes.get(id)
    }
    function sameChannel(first,second) {
        return first===second || (typeof runtime.sharesTransport==="function" && runtime.sharesTransport(first,second))
    }
    function report(job,error) {
        if(!job)return
        if(job.receipt) {const cb=job.receipt;job.receipt=null;cb(error||"")}
        if(job.waiters?.length) {
            const list=job.waiters;job.waiters=[]
            for(const cb of list) if(cb) cb(error||"")
        }
    }
    function request(row, op, value, quiet, pulseMs, receipt) {
        const d=device(row)
        if(row.kind!=="自由协议" && !String(row.address||"").trim()){if(!quiet)notice("请先在变量配置中填写设备地址");return false}
        if(!runtime || !d || !d.online || row.kind==="自由协议" || (op==="read" ? row.access==="WO" : row.access==="RO")){
            if(!quiet)notice("设备离线或变量权限不允许该操作")
            return false
        }
        if(terminal && sameChannel(terminal.id,d.id)){if(!quiet)notice("自由协议收发期间，常规读写暂停");return false}
        const l=lane(d.id)
        if(l.queue.length>=64){if(!quiet)notice(row.name+" · 设备队列已满，请稍后重试");return false}
        if(op==="read") {
            const existing = (l.active?.key===row.key && l.active.op==="read") ? l.active
                           : l.queue.find(q=>q.key===row.key && q.op==="read")
            if(existing) {
                // Coalesce identical concurrent read requests into the single in-flight/queued wire frame.
                if(!existing.waiters)existing.waiters=[]
                if(receipt)existing.waiters.push(receipt)
                if(!quiet)existing.quiet=false
                return true
            }
        }
        if(op==="write" && (l.pulse?.key===row.key || l.queue.some(q=>q.key===row.key && q.pulseMs>0))){
            if(!quiet)notice(row.name+" · 上一次脉冲尚未完成")
            return false
        }
        const job={key:row.key,label:row.name+" / "+row.address,signature:wireSignature(row),op:op,input:value,quiet:quiet,pulseMs:pulseMs||0,receipt:receipt}
        l.queue.push(job)
        dispatch(d,l)
        return true
    }
    function dispatch(d,l) {
        if(!runtime || !d.online || l.active)return
        if(l.pulse){
            const p=l.pulse
            if(p.due && p.due<=Date.now()){
                if(routeSignature(d)!==p.route){cancelLane(d.id,"设备映射已改变");return}
                const q={key:p.key,op:"write",quiet:true,signature:p.signature,phase:"reset",token:"var/"+(++serial)}
                p.due=0;l.active=q
                runtime.writeVariable(d.id,q.token,p.snapshot,"0")
            }
            return
        }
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
            if(q.pulseMs>0){
                q.phase="assert"
                l.pulse={key:row.key,name:row.name,signature:q.signature,route:routeSignature(d),snapshot:Object.assign({},row),due:0,receipt:q.receipt}
                q.receipt=null
            }
            q.token="var/"+(++serial); l.active=q
            if(q.op==="read")runtime.readVariable(d.id,q.token,row)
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
        if(q.phase && l.pulse){
            const p=l.pulse
            if(q.phase==="assert" && !error){
                p.due=Date.now()+q.pulseMs
                notice(p.name+" · 脉冲置位已确认，等待复位")
                schedulePulse()
            } else if(q.phase==="reset" && error && !p.retried && d && d.online){
                // A latched start/stop bit is worse than a second write: try the reset once more.
                p.retried=true;p.due=Date.now()+200
                notice(p.name+" · 脉冲复位未确认："+error+"，正在重试")
                schedulePulse()
            } else {
                l.pulse=null
                report(p,error)
                if(error)notice(p.name+(q.phase==="assert"?" · 脉冲置位未确认，未安排复位：":" · 脉冲复位未确认：")+error+"，请核对现场")
                else notice(p.name+" · 脉冲复位已确认")
            }
        }
        if(!q.phase)report(q,error || (q.invalid?"点位已改变":""))
        if(!q.invalid && row && d && d.online && q.signature===wireSignature(row)) {
            if(q.quiet && !q.phase && q.op==="read" && !!error!==!!row.error)
                logged(error ? row.name+" / "+row.address+" · 轮询失败："+error : row.name+" / "+row.address+" · 轮询已恢复",error?"WRN":"INF")
            if(q.op==="read"){
                const now=Date.now(), awaitingRead=!!row.awaitingRead && !!error
                const patch={updated:store.clock(),observedAt:now,age:awaitingRead?"等待读取":"0.0s",
                    value:String(error||value),error:!!error,stale:awaitingRead,awaitingRead:awaitingRead,lastReadAt:error?0:now}
                if(!error)patch.lastReadValue=String(value)
                store.update(row.key,patch)
            }
            if(!q.quiet && !q.phase)notice(error ? row.name+" · "+error : row.name+(q.op==="write" ? " · 已写入" : " · 已读取"))
        }
        if(q.op==="write" && !q.phase && !q.quiet && (q.invalid || !row || !d || !d.online || q.signature!==wireSignature(row))){
            notice(q.label+(error?" · 原点位写入失败："+error:" · 原点位写入已确认，当前点表已变更"))
        }
        Qt.callLater(pump)
    }
    function invalidate() {
        lanes.forEach(function(l,id) {
            const target=devices.find(d=>d.id===id)
            if(l.pulse && (!target || routeSignature(target)!==l.pulse.route)){cancelLane(id,"设备映射已改变");return}
            if(l.active) {
                const row=store.lookup(l.active.key)
                if(!row || wireSignature(row)!==l.active.signature)l.active.invalid=true
            }
            l.queue=l.queue.filter(q=>{
                const r=store.lookup(q.key),valid=!!r && wireSignature(r)===q.signature
                if(!valid && q.op==="write"){report(q,"点位已改变");notice("点位已改变，已取消待发写入")}
                return valid
            })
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
    function schedulePulse() {
        var next=Infinity
        lanes.forEach(l=>{if(l.pulse?.due)next=Math.min(next,l.pulse.due)})
        pulseTimer.stop()
        if(Number.isFinite(next)){pulseTimer.interval=Math.max(1,next-Date.now());pulseTimer.start()}
    }
    function cancelLane(id,reason,keepReset){
        const l=lanes.get(id)
        if(!l)return
        report(l.active,reason);report(l.pulse,reason)
        for(const q of l.queue)report(q,reason)
        if(l.pulse && keepReset){
            orphans.set(id,{key:l.pulse.key,name:l.pulse.name,signature:l.pulse.signature,route:l.pulse.route,snapshot:l.pulse.snapshot})
            notice(l.pulse.name+" · "+reason+"，脉冲复位将在自动重连后补发")
        }
        else if(l.pulse)notice(l.pulse.name+" · "+reason+"，脉冲复位未确认，请核对现场")
        else if(l.active?.op==="write")notice(reason+"，在途写入结果未确认")
        if(l.queue.some(q=>q.op==="write"))notice(reason+"，队列中的待发写入已取消")
        lanes.delete(id)
    }
    function reset() {
        if(terminal)endRaw()
        terminal=null;lanes.forEach((l,id)=>cancelLane(id,"点表或工程已切换"));due.clear();pulseTimer.stop()
        orphans.forEach(o=>notice(o.name+" · 点表或工程已切换，待补发的脉冲复位已取消，请核对现场"));orphans.clear()
    }
    function linkState(id,state) {
        if(!runtime)return
        if(state==="online"){
            const o=orphans.get(id)
            if(!o)return
            orphans.delete(id)
            const d=devices.find(item=>item.id===id)
            if(!d || routeSignature(d)!==o.route){notice(o.name+" · 设备映射已改变，脉冲复位未补发，请核对现场");return}
            lane(id).pulse={key:o.key,name:o.name,signature:o.signature,route:o.route,snapshot:o.snapshot,due:Date.now(),retried:false}
            notice(o.name+" · 设备已重连，正在补发脉冲复位")
            Qt.callLater(pump)
            return
        }
        // Only an automatic retry (reconnecting / connecting) keeps a lost reset; an operator disconnect drops it.
        const retrying=state==="reconnecting" || state==="connecting" && orphans.has(id)
        if(!retrying && orphans.has(id)){
            notice(orphans.get(id).name+" · 设备已断开，待补发的脉冲复位已取消，请核对现场")
            orphans.delete(id)
        }
        cancelLane(id,"设备已断开",state==="reconnecting")
        if(terminal && terminal.id===id){
            terminal=null;terminalState(false,false,"设备已断开",true)
        }
        const keys=store.markDeviceOffline(id)
        keys.forEach(key=>due.delete(key))
    }
    function beginRaw(row) {
        const d=device(row)
        if(!runtime || !d?.online || terminal)return false
        for(const [other,l] of lanes){
            if(other!==d.id && sameChannel(other,d.id) && (l.pulse || l.queue.some(job=>job.pulseMs>0))){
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
    function pump() {
        if(!runtime || !onlineDevices.length)return
        const now=Date.now()
        for(const d of onlineDevices){
            const l=lane(d.id)
            dispatch(d,l)
            if(typeof runtime.rawOwnsTransport==="function" && runtime.rawOwnsTransport(d.id))continue
            if(l.active || l.pulse || l.queue.length || (terminal && terminal.id===d.id))continue
            let chosen=null,earliest=Infinity
            for(const r of store.layout.polling.get(d.id) || []) {
                if(device(r)?.id!==d.id)continue
                const t=due.get(r.key)||0
                if(t<=now && t<earliest){chosen=r;earliest=t}
            }
            if(chosen){
                due.set(chosen.key,now+Math.max(1,chosen.period))
                request(chosen,"read","",true)
            }
        }
        if(now-lastAgeTick<1000)return
        lastAgeTick=now
        store.refreshAges(now, onlineDevices)
    }
    Timer {id:pulseTimer;onTriggered:{session.pump();session.schedulePulse()}}
    Timer {interval:50;repeat:true;running:!!session.runtime;onTriggered:session.pump()}
    Connections {
        target:session.runtime
        ignoreUnknownSignals:true
        function onRawBytesReceived(id,token,size){if(session.isRawReply(id,token))session.terminalBytes(size)}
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
