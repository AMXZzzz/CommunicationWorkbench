import QtQml
import "VariableImport.js" as Importer

QtObject {
    id: workspace
    property var devices:[]
    property var runtime:null
    property var hooks:null
    property var journal:null
    property var templateRecords:[]
    property var commitConfig:null
    signal notify(string message)
    signal logged(string message,string level)
    signal validation(string key,string message)
    signal reloaded()
    property bool remoteCapture:false
    property var remoteTraffic:({bytes:0,text:"",hex:"",feedback:"",error:false})
    readonly property VarWorkingSet store:VarWorkingSet {
        objectName:"variableStore"
        devices:workspace.devices
        commitConfig:workspace.commitConfig
        onConfigurationChanged:workspace.live.invalidate()
    }
    readonly property VarLiveSession live:VarLiveSession {
        journal:workspace.journal
        store:workspace.store;devices:workspace.devices;runtime:workspace.runtime
        onNotice:message=>workspace.notify(message)
        onLogged:(message,level)=>workspace.logged(message,level)
        onTerminalState:function(active,pending,message,failed){
            if(!workspace.remoteCapture)return
            workspace.remoteTraffic.feedback=message;workspace.remoteTraffic.error=failed
            if(!active&&!pending)workspace.remoteCapture=false
        }
        onTerminalFrame:(text,hex)=>workspace.rawDisplay(text,hex)
        onTerminalPreview:(text,hex)=>workspace.rawDisplay(text,hex)
        onTerminalBytes:count=>{if(workspace.remoteCapture)workspace.remoteTraffic.bytes+=count}
        onTerminalSent:function(count,error){
            if(!workspace.remoteCapture)return
            workspace.remoteTraffic.feedback=error||("已发送 "+count+" 字节")
            workspace.remoteTraffic.error=!!error
        }
    }
    readonly property TemplatePlan templatePlan:TemplatePlan {
        store:workspace.store;devices:workspace.devices;records:workspace.templateRecords
    }
    function rawDisplay(text,hex){if(remoteCapture){remoteTraffic.text=text;remoteTraffic.hex=hex}}
    function loadConfig(rows){
        live.reset();remoteCapture=false;store.load(rows);reloaded()
    }
    function isOnline(index){return index>=0&&!!devices[index]&&devices[index].online}
    onDevicesChanged: if(store && live){store.remapDevices(devices);live.invalidate()}
    readonly property var variableRows:store.rows
    readonly property var configuredRows:store.layout.all
    readonly property var rowPositions:store.layout.positions
    readonly property int readingRevision:store.readingRevision
    function rowFor(key){return store.lookup(key)}
    function exportConfig(){return configuredRows.map(row=>store.configOf(row))}
    function remoteRead(key,receipt){
        const row=store.lookup(key)
        if(!row||!isOnline(row.device)||row.kind==="自由协议"||row.access==="WO")return false
        return live.request(row,"read","",true,0,receipt)
    }
    function remoteRawState(){return Object.assign({active:!!live.terminal,key:live.terminal?.key||"",token:live.terminal?.token||"",phase:live.terminal?.phase||""},remoteTraffic)}
    function remoteClearRaw(){if(remoteCapture && live.terminal){runtime.clearRawDisplay(live.terminal.id,live.terminal.token);remoteTraffic.bytes=0;remoteTraffic.text="";remoteTraffic.hex=""}}
    function previewImport(text,mode,route) {
        const p=Importer.planImport(store,devices,text,mode,route)
        return p.error?{error:p.error}:{records:p.rows.map(r=>store.configOf(r)),added:p.added,removed:p.removed,skipped:p.skipped}
    }
    function remoteStartRaw(key){
        const row=store.lookup(key)
        if(!row||row.kind!=="自由协议"||live.terminal)return false
        remoteCapture=true;remoteTraffic={bytes:0,text:"",hex:"",feedback:"",error:false}
        if(live.beginRaw(row))return true
        remoteCapture=false;return false
    }
    function remoteStopRaw(){live.endRaw()}
    function remoteTemplate(templateId,deviceId,chosen){
        const preview=templatePlan
        preview.templateId=templateId;preview.deviceId=deviceId;preview.rebuild()
        if(preview.error||!preview.chosenDevice||!preview.template)return {error:preview.error||"请选择有效模板及设备"}
        if(chosen===undefined)return {obsolete:preview.obsoleteKeys.length,slots:preview.edits.map(x=>({id:x.id,name:x.name,address:x.address,ownerName:x.ownerName,include:x.include,status:x.status,conflict:x.conflict}))}
        if(!Array.isArray(chosen))return {error:"请重新预览模板"}
        const edits=new Map(chosen.map(x=>[x.id,x]))
        preview.edits=preview.edits.map(x=>Object.assign({},x,{include:edits.has(x.id),address:String(edits.get(x.id)?.address??x.address)}))
        preview.confirm()
        return preview.error?{error:preview.error}:{ok:true,message:"模板已应用"}
    }
    function remoteSendRaw(value,hex){
        if(live.terminal?.phase!=="active"||typeof value!=="string")return false
        const row=store.lookup(live.terminal.key)
        if(!value.length && !row?.txStart && !row?.txEnd)return false
        live.sendRaw(value,hex);return true
    }
    function acceptsRemoteRow(v){
        return v && typeof v.name==="string" && v.name.trim() && store.kinds.includes(v.kind)
            && (v.kind==="自由协议"?v.access==="RAW":typeof v.address==="string"&&(v.address.trim()||v.templateId)&&["RW","RO","WO"].includes(v.access))
    }
    function remoteConfigure(records){
        const rows=records.map(v=>{
            const old=store.lookup(v.key), owner=store.indexFor(v.deviceId)
            return store.revisedRow(old,Object.assign(store.configOf(v),{device:owner,key:v.key}))
        })
        return store.commitRows(rows)
    }

    function requestCommand(key,input,pulseMs,receipt,source,fromLine=false){
        var target=store.lookup(key)
        if(!target || !isOnline(target.device) || target.access==="RO" || target.kind==="自由协议"){
            notify("设备离线、点位不存在或变量不允许写入");return false
        }
        var result=store.formatInput(target.kind,String(input),target.decimals)
        if(result.error){receipt?.rejected?.("InvalidValue",result.error);validation(key,result.error);notify(result.error);return false}
        validation(key,"")
        if(hooks && !fromLine){
            const device=live.device(target)
            const signature=live.wireSignature(target)
            const ctx={Action:"变量写入",Name:target.name,Source:source?.name||"本机手动",
                SourceProject:source?.extensionId||"",
                VariableId:key,DeviceId:device.id,Value:String(result.value),
                Targets:[{StationId:"",Name:target.name,DeviceId:device.id,VariableId:key,Value:String(result.value),Error:""}]}
            const validate=()=>{
                const current=store.lookup(key)
                return !current || !isOnline(current.device) || live.wireSignature(current)!==signature ||
                    (receipt?.valid && !receipt.valid())?"写入已撤销、设备离线或点位已改变":""
            }
            const write=(op,reply)=>{
                const current=store.lookup(key)
                const parsed=store.formatInput(current.kind,ctx.Value,current.decimals)
                if(parsed.error)return reply(hooks.failure(parsed.error,true))
                const done=error=>reply({Success:!error,Error:error||"",
                    Items:[Object.assign({},ctx.Targets[0],{Error:error||""})]})
                done.valid=op.valid
                done.rejected=(code,message)=>{done.problem=message;receipt?.rejected?.(code,message)}
                if(!live.request(current,"write",parsed.value,!!receipt,Math.max(0,Number(pulseMs)||0),done,source))
                    reply(hooks.failure(done.problem||"写入未受理"))
            }
            const finish=outcome=>{
                const error=outcome.Success?"":outcome.Error||"Hook 拒绝写入"
                if(error || outcome.Replaced)hooks.workspace.showNotice(target.name+" · "+(error||"由扩展执行"),error?"WRN":"INF","Hook")
                if(receipt){
                    receipt.value=ctx.Value
                    if(outcome.Cancelled)receipt.rejected?.("Rejected",error)
                    receipt(error)
                }
            }
            if(hooks.dispatch(ctx,write,finish,validate))return true
        }
        return live.request(target,"write",result.value,!!receipt,Math.max(0,Number(pulseMs)||0),receipt,source)
    }
}
