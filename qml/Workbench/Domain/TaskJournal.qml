import QtQml
import QtQml.Models

QtObject {
    id: journal
    property var store:null
    property var desktop:null
    property var web:null
    function identify(source){
        const s=source||web||{name:"本机"}
        const actor=s.actor || (s.id?s.name:desktop?.user||"本机")
        return Object.assign({},s,{actor,role:s.role||(s.id?"扩展":desktop?.role||""),ip:s.ip||"本机"})
    }
    readonly property ListModel records:ListModel {}
    property var queue:[]
    property var latest:new Map()
    property var writes:new Map()
    property int revision:0
    property string error:""
    property int failures:0
    property int unrecorded:0
    property int unsaved:0
    function load(){
        if(!store?.recentActions)return
        if(store.recoverActions)flush()
        const rows=store.recentActions()
        for(let i=rows.length-1;i>=0;--i) add(rows[i],false)
    }
    // Older desktop builds only recorded sign-ins in this project's audit log.
    function previousLogins(){
        const names=[]
        const seen=new Set()
        for(let i=0;i<records.count;++i){
            const row=records.get(i)
            if(row.kind!=="账号" || row.failed || row.project)continue
            const [action,name]=row.message.split(" · ")
            if(!name || seen.has(name))continue
            if(action==="删除账号" || action==="新建账号"){seen.add(name);continue}
            if((action==="登录" || action==="创建管理员") && row.source==="本机 · "+name){
                seen.add(name)
                names.push(name)
            }
        }
        return names
    }
    function record(source,kind,message,failed=false,signature="",input="",fields={}){
        const identity=identify(source)
        const stamp=Qt.formatDateTime(new Date(),"yyyy-MM-dd HH:mm:ss.zzz")
        const text=String(message??"").replace(/[\r\n\t]+/g," ").slice(0,1024)
        const row={stamp,source:String(identity.name),project:String(identity.id||""),kind,message:text,
            actor:identity.actor,role:identity.role,ip:identity.ip,request:String(identity.request||""),
            device:fields.device||"",point:fields.point||"",address:fields.address||"",
            oldValue:fields.oldValue??"",observedAt:String(fields.observedAt||""),newValue:fields.newValue??"",
            result:fields.result||(failed?"失败":"成功"),failed:!!failed,signature,input:String(input).slice(0,128)}
        add(row,true)
    }
    function add(row,persist) {
        if(row.project)latest.set(row.project,row)
        if(row.signature&&!row.failed&&row.kind==="写入")writes.set(row.signature,row)
        records.insert(0,Object.assign({actor:"",ip:"",role:"",point:"",oldValue:"",newValue:"",request:""},row))
        if(records.count>300)records.remove(300)
        ++revision
        if(!persist||!store?.appendActions)return
        if(queue.length>=8192){
            ++unrecorded
            error="审计缓冲已满，未记录 "+unrecorded+" 条，请检查存储"
            return
        }
        queue.push(row)
        unsaved=queue.length
        if(queue.length>=100 && !failures)flush()
        else if(!timer.running)timer.start()
    }
    readonly property Timer timer:Timer {interval:300;onTriggered:journal.flush()}
    function flush(){
        if(!store)return ""
        timer.stop()
        let message=""
        const durable=!!store.stageActions && !!store.recoverActions
        while(queue.length){
            const batch=queue.slice(0,100)
            message=durable?store.stageActions(batch):store.appendActions(batch)
            if(message)break
            queue=queue.slice(batch.length)
        }
        unsaved=queue.length
        if(!message && durable)message=store.recoverActions()
        if(message){
            failures=Math.min(7,failures+1)
            timer.interval=Math.min(30000,500*Math.pow(2,failures-1))
            timer.restart()
        }else{
            failures=0
            timer.interval=300
        }
        error=(message||"")+(unrecorded?" · 未记录 "+unrecorded+" 条":"")
        return error
    }
    function lastWrite(signature){const rev=revision;return writes.get(signature)||null}
    function lastTask(id){const rev=revision;return latest.get(id)||null}
    Component.onDestruction:flush()
}
