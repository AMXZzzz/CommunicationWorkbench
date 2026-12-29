import QtQml
import Workbench.Models
import "BindingCatalog.js" as Bindings

QtObject {
    id: session
    required property var store
    property var runtime: null
    property var journal:null
    readonly property var trends:journal?.store?.trends||null
    property var trendWires:new Map()
    function chartable(row){
        return !!row && row.access!=="WO" && !["String","StringFp","Hex","自由协议"].includes(row.kind)
    }
    function trendChannel(key){
        const row=store.lookup(key)
        if(!chartable(row))return null
        const wire=wireSignature(row)
        if(!wire)return null
        return {wire,key,name:row.name,device:device(row)?.name||"",address:row.address,
                unit:row.unit||"",period:Math.max(row.poll?Number(row.period)||200:0,
                    trends?.policy?.onChange?trends.policy.heartbeatMs:trends?.policy?.intervalMs||0)}
    }
    function trendQuery(owner,keys,span,end,csv,file){
        if(!trends || !Array.isArray(keys) || keys.length<1 || keys.length>4)return ""
        const series=keys.map(k=>trendChannel(k))
        if(series.some(s=>!s))return ""
        return trends.request(owner,series,span,end,csv,file||"")
    }
    property var devices: []
    readonly property var onlineDevices: devices.filter(d=>d.online && d.id)
    property int serial: 0
    property var lanes: new Map()
    property int pollGeneration: 0
    property bool stopping: false
    // The manual/remote console has one selection. SDK sessions share its transport locks.
    property var terminal: null
    readonly property var rawChannels: new Map()
    signal channelState(var channel,bool active,string error)
    signal channelSent(var channel,int count,string error)
    signal channelFrame(var channel,string text,string hex)
    property double lastAgeTick: 0
    signal notice(string message)
    // Log-only messages: background polling failures and recoveries, once per state change.
    signal logged(string message, string level)
    signal terminalState(bool active, bool pending, string message, bool failed)
    signal terminalFrame(string text, string hex)
    signal terminalBytes(double count)
    signal terminalPreview(string text,string hex)
    signal terminalSent(int count, string error)
    signal readingApplied(string key,string value,string error,double sampledAt,bool polling)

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
    function report(job,error,readValue) {
        if(!job)return
        if(job.op==="write" && journal) {
            const value=job.pulseMs?"脉冲 "+job.pulseMs+" ms，复位 0":String(job.input)
            const result=error?"失败 · "+error:"已确认"
            if(trends && job.chartable)trends.push(job.signature,Date.now(),String(job.input),"写入 "+value+" · "+result,2)
            journal.record(job.source,"写入",job.deviceName+" · "+job.label+" ← "+value+" · "+result,!!error,job.signature,value,
                           {device:job.deviceName,point:job.key,address:job.address,oldValue:job.oldValue,
                            observedAt:job.observedAt,newValue:String(job.input),result})
        }
        function finish(cb) {
            if(job.op==="read")cb(error||"",error?"":readValue)
            else cb(error||"")
        }
        if(job.receipt) {const cb=job.receipt;job.receipt=null;finish(cb)}
        if(job.waiters?.length) {
            const list=job.waiters;job.waiters=[]
            for(const cb of list) if(cb)finish(cb)
        }
    }
    function rawBusy(id) {
        for(const other of rawChannels.keys())if(sameChannel(other,id))return true
        return false
    }
    function request(row, op, value, quiet, pulseMs, receipt, source) {
        return enqueue(row,{op,input:value,quiet,pulseMs:pulseMs||0,receipt,source,shareRead:op==="read"})
    }
    // Each SDK call requests its own frame, then publishes the normal manual sample.
    function readOnce(row, receipt) {
        return enqueue(row,{op:"read",quiet:true,receipt,shareRead:false})
    }
    function enqueue(row, job) {
        if(stopping)return false
        const {op,quiet,pulseMs,receipt}=job
        const d=device(row)
        if(row.kind!=="自由协议" && !String(row.address||"").trim()){
            receipt?.rejected?.("InvalidConfig","未填写设备地址")
            if(!quiet)notice("请先在变量配置中填写设备地址")
            return false
        }
        if(!runtime || !d || !d.online || row.kind==="自由协议" || (op==="read" ? row.access==="WO" : row.access==="RO")){
            if(!quiet)notice("设备离线或变量权限不允许该操作")
            return false
        }
        if(rawBusy(d.id)){if(!quiet)notice("自由协议收发期间，常规读写暂停");return false}
        const l=lane(d.id)
        const signature=wireSignature(row)
        if(job.shareRead) {
            // A write to any key can change an overlapping register or trigger a PLC action.
            const tail=l.queue.length ? l.queue[l.queue.length-1] : l.active
            const existing=tail?.shareRead && !tail.invalid && tail.signature===signature ? tail : null
            if(existing) {
                // Coalesce identical concurrent read requests into the single in-flight/queued wire frame.
                if(!existing.waiters)existing.waiters=[]
                if(receipt)existing.waiters.push(receipt)
                if(!quiet)existing.quiet=false
                return true
            }
        }
        if(l.queue.length>=64){
            receipt?.rejected?.("QueueFull","设备队列已满，请稍后重试")
            if(!quiet)notice(row.name+" · 设备队列已满，请稍后重试")
            return false
        }
        if(op==="write" && (l.active?.pulseMs>0 && l.active.key===row.key || l.queue.some(q=>q.key===row.key && q.pulseMs>0))){
            receipt?.rejected?.("PulsePending","上一次脉冲尚未完成")
            if(!quiet)notice(row.name+" · 上一次脉冲尚未完成")
            return false
        }
        job.key=row.key
        job.label=row.name+" / "+row.address
        job.signature=signature
        if(op==="write"){
            job.source=job.source||{name:"本机手动"}
            if(journal?.identify)job.source=journal.identify(job.source)
            if(!job.source.request)job.source=Object.assign({},job.source,{request:Date.now().toString(36)+"-"+(++serial).toString(36)})
            job.deviceName=d.name
            job.address=row.address
            job.chartable=chartable(row)
        }
        l.queue.push(job)
        dispatch(d,l)
        return true
    }
    function dispatch(d,l) {
        if(!runtime || !d.online || l.active)return
        const channel=rawChannels.get(d.id)
        while(l.queue.length) {
            const q=l.queue.shift(),row=store.lookup(q.key)
            if(!row || q.signature!==wireSignature(row) || (q.source?.valid && !q.source.valid()) || (q.receipt?.valid && !q.receipt.valid())){
                report(q,"已撤销或点位已改变");if(q.op==="write")notice("已取消待发写入");continue
            }
            if(q.op==="write" && row.lastReadAt && !row.error){
                q.oldValue=String(row.lastReadValue??"").slice(0,256)
                q.observedAt=row.lastReadAt
            }
            q.token="var/"+(++serial); l.active=q
            if(q.op==="read")runtime.readVariable(d.id,q.token,row)
            else {
                const point=q.source?.desktop ? Object.assign({},row,{_desktopCommand:true}) : row
                if(q.receipt?.request)journal?.record(q.source,"指令",q.label+" · "+(q.receipt.round?"补发 "+q.receipt.round:"首次下发"))
                if(q.pulseMs>0)runtime.pulseVariable(d.id,q.token,point,q.input,q.pulseMs)
                else runtime.writeVariable(d.id,q.token,point,q.input)
            }
            return
        }
        if(channel?.phase!=="waiting")return
        const raw=store.lookup(channel.key)
        if(!raw || wireSignature(raw)!==channel.signature){endRaw(channel);return}
        channel.phase="starting"
        channel.framing=JSON.stringify([raw.rxStart,raw.rxEnd,raw.txStart,raw.txEnd,raw.split!==false])
        runtime.startRaw(d.id,channel.token,raw.split===false ? Object.assign({},raw,{rxStart:"",rxEnd:""}) : raw)
    }
    function processResult(id, token, operation, value, error) {
        const l=lanes.get(id)
        if(!runtime || !l || !l.active || l.active.token!==token || l.active.op!==operation)return
        const q=l.active
        l.active=null
        const row=store.lookup(q.key), d=device(row)
        const current=!q.invalid && row && d?.online && q.signature===wireSignature(row)
        if(q.pulseMs>0)notice(q.label+" · "+(error||"脉冲复位已确认"))
        if(current) {
            if(q.op==="read")applyReading(row,value,error,Date.now(),q.quiet)
            if(!q.quiet && !q.pulseMs)notice(error ? row.name+" · "+error : row.name+(q.op==="write" ? " · 已写入" : " · 已读取"))
        }
        if(q.op==="write" && !q.pulseMs && !q.quiet && !current){
            notice(q.label+(error?" · 原点位写入失败："+error:" · 原点位写入已确认，当前点表已变更"))
        }
        const invalid=q.op==="read" ? !current : q.invalid && !q.pulseMs
        report(q,error || (invalid?"点位已改变":""),value)
        Qt.callLater(pump)
    }
    function invalidate() {
        trendWires.clear()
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
        for(const channel of Array.from(rawChannels.values())) {
            const r=store.lookup(channel.key)
            if(!r || wireSignature(r)!==channel.signature || !device(r)?.online)endRaw(channel)
            else if(channel.phase==="active" && typeof runtime.updateRawOptions==="function"){
                const config=JSON.stringify([r.rxStart,r.rxEnd,r.txStart,r.txEnd,r.split!==false])
                if(config!==channel.framing){
                    channel.framing=config
                    const preview=runtime.updateRawOptions(channel.id,channel.token,r)
                    if(!channel.client && preview && preview.hex!==undefined)terminalPreview(preview.text,preview.hex)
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
        for(const channel of Array.from(rawChannels.values())){
            endRaw(channel)
            if(rawChannels.get(channel.id)===channel)finishRaw(channel,"工程已切换")
        }
        lanes.forEach((l,id)=>cancelLane(id,"点表或工程已切换",false))
    }
    function linkState(id,state,message) {
        if(!runtime)return
        if(state==="online"){Qt.callLater(pump);return}
        cancelLane(id,"设备已断开",state==="reconnecting" || state==="connecting")
        const channel=rawChannels.get(id)
        if(channel)finishRaw(channel,message||"设备已断开")
        store.markDeviceOffline(id)
    }
    function beginRaw(row,client=null) {
        const d=device(row)
        if(!runtime || !d?.online || (!client && terminal) || rawBusy(d.id))return false
        for(const [other,l] of lanes){
            if(other!==d.id && sameChannel(other,d.id) && (l.active?.pulseMs>0 || l.queue.some(job=>job.pulseMs>0))){
                notice("同一串口的另一个工站仍有脉冲待复位，请在复位后开始收发")
                return false
            }
        }
        const channel={id:d.id,key:row.key,token:"raw/"+(++serial),signature:wireSignature(row),phase:"waiting",client}
        rawChannels.set(d.id,channel)
        if(!client){
            terminal=channel
            terminalState(false,true,"正在取得设备通道",false)
        }
        dispatch(d,lane(d.id))
        return true
    }
    function finishRaw(channel,error) {
        rawChannels.delete(channel.id)
        if(!channel.client){
            terminal=null
            terminalState(false,false,error||"已停止收发",!!error)
        }
        channelState(channel,false,error)
        Qt.callLater(pump)
    }
    function endRaw(active=terminal) {
        if(!active || active.phase==="stopping")return
        if(active.phase==="waiting" || !runtime)finishRaw(active,"")
        else {
            active.phase="stopping"
            if(!active.client)terminalState(false,true,"正在停止收发",false)
            runtime.stopRaw(active.id,active.token)
        }
    }
    function sendRaw(payload,hex,channel=terminal) {
        if(!channel || channel.phase!=="active" || !runtime)return
        runtime.sendRaw(channel.id,channel.token,payload,hex)
    }
    function rawReply(id,token) {
        const channel=rawChannels.get(id)
        return channel?.token===token?channel:null
    }
    function applyReading(row,value,error,now,quiet,polling=false) {
        if(quiet && !!error!==!!row.error)
            logged(error ? row.name+" / "+row.address+" · 轮询失败："+error : row.name+" / "+row.address+" · 轮询已恢复",error?"WRN":"INF")
        const awaitingRead=!!row.awaitingRead && !!error
        const patch={updated:Qt.formatTime(new Date(now),"HH:mm:ss"),observedAt:now,age:awaitingRead?"等待读取":"0.0s",
            value:String(error||value),error:!!error,stale:awaitingRead,awaitingRead:awaitingRead,lastReadAt:error?0:now}
        if(!error)patch.lastReadValue=String(value)
        store.update(row.key,patch)
        if(trends && chartable(row)){
            let wire=trendWires.get(row.key)
            if(!wire){wire=wireSignature(row);trendWires.set(row.key,wire)}
            trends.push(wire,now,error?"":String(value),error||"",error?1:0)
        }
        readingApplied(row.key,String(value),error||"",now,polling)
    }
    function syncPolling(){
        trendWires.clear()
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
        function onRawBytesReceived(id,token,size){if(session.terminal?.id===id && session.terminal.token===token)session.terminalBytes(size)}
        function onPulseNotice(id,token,message){
            const q=session.lanes.get(id)?.active
            if(q && q.token===token){
                session.notice(q.label+" · "+message)
                session.journal?.record(q.source,"脉冲",q.label+" · "+message,message.includes("未确认"))
            }
        }
        function onPollResult(id,key,generation,value,error,sampledAt){
            if(generation!==session.pollGeneration)return
            const r=session.store.lookup(key)
            if(!r || r.deviceId!==id || !session.device(r)?.online || !r.poll)return
            session.applyReading(r,value,error,Number(sampledAt),true,true)
        }
        function onVariableResult(id,token,operation,value,error){session.processResult(id,token,operation,value,error)}
        function onDeviceStateChanged(id,state,message){session.linkState(id,state,message)}
        function onRawStateChanged(id,token,active,error){
            const channel=session.rawReply(id,token)
            if(!channel)return
            if(!active || error){session.finishRaw(channel,error);return}
            if(channel.phase==="stopping")return
            channel.phase="active"
            if(!channel.client)session.terminalState(true,false,"收发中",false)
            session.channelState(channel,true,"")
            session.invalidate()
        }
        function onRawFrame(id,token,text,hex,bodyBytes) {
            const channel=session.rawReply(id,token)
            if(channel?.phase!=="active")return
            const row=session.store.lookup(channel.key)
            if(!row || session.wireSignature(row)!==channel.signature)return
            // Snapshot the format with the value. A later terminal setting must not relabel old data.
            const now=Date.now(), rawHex=!!row.rxHex
            session.store.update(row.key,{value:rawHex ? hex : text,rawHex,
                rawBytes:rawHex ? Math.floor((hex.length+1)/3) : bodyBytes,
                observedAt:now,updated:Qt.formatTime(new Date(now),"HH:mm:ss"),age:"0.0s",
                error:false,stale:false,awaitingRead:false})
            if(!channel.client)session.terminalFrame(text,hex)
            session.channelFrame(channel,text,hex)
        }
        function onRawSent(id,token,count,error){
            const channel=session.rawReply(id,token)
            if(channel?.phase!=="active")return
            if(!channel.client)session.terminalSent(count,error)
            else session.channelSent(channel,count,error)
        }
    }
}
