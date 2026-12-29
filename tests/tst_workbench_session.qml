import QtQml
import QtTest
import Workbench.Shell

TestCase {
    id:test
    name:"WorkbenchSession"
    QtObject {
        id:storage
        property string error:""
        property var saved:null
        property int attempts:0
        function save(doc,replace) {attempts++;if(!error)saved=JSON.parse(JSON.stringify(doc));return error}
        function checkConfiguration(doc){return ""}
        function load(){return {project:saved}}
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
        function saveAlarmHistory(events){return ""}
    }
    QtObject {
        id:transport
        property var supportedProtocols:["modbus-tcp"]
        property var calls:[]
        property var pollKeys:[]
        property int generation:0
        signal pollResult(string id,string key,int generation,string value,string error,double sampledAt)
        function replacePolling(rows,revision){
            pollKeys=rows.map(r=>r.key)
            generation=revision
        }
        signal deviceStateChanged(string id,string state,string message)
        signal variableResult(string id,string token,string op,string value,string error)
        function connectDevice(id,d){calls=calls.concat(["connect "+id])}
        function disconnectDevice(id){calls=calls.concat(["disconnect "+id])}
        function pulseVariable(id,token,row,value,ms){calls=calls.concat([token])}
    }
    WorkbenchSession {id:work;runtime:transport;projectStore:storage}
    Component {
        id:desktopWindow
        Main {workspace:work;runtime:transport;accessGate:isolatedAccounts;systemAnimationsEnabled:false;visible:false}
    }
    function init(){
        storage.error=""
        storage.saved={devices:[{id:"d",name:"设备",endpoint:"localhost:1502",order:"ABCD",protocol:"modbus-tcp",autoConnect:false}],
            variables:[{key:"a",deviceId:"d",name:"状态",kind:"UInt16",address:"40001",access:"RW"}],
            lines:[],templates:[]}
        work.openProject()
        transport.calls=[]
        storage.attempts=0
    }
    function act(data){
        const state=work.remoteRequest("state",{owner:"test"})
        verify(!!state.revision,JSON.stringify(state))
        return work.remoteRequest("action",Object.assign({owner:"test",revision:state.revision},data))
    }
    function test_saved_guard_without_desktop(){
        const rule={project:"Required",action:"变量写入",phase:"before",lineId:"",targetId:"a",priority:0}
        work.applyDocument(Object.assign({},storage.saved,{operationHooks:[rule]}))
        transport.deviceStateChanged("d","online","")
        let issue=""
        verify(work.variables.requestCommand("a","1",50,error=>{issue=error}))
        verify(issue.includes("Required") && issue.includes("未运行"),issue)
        compare(transport.calls,[])
        compare(work.hooks.activeCount,0)
        compare(work.hooks.pendingCount,0)
        compare(work.document().operationHooks,[rule])
    }
    function test_desktop_startup_preserves_saved_polling(){
        const first=storage.saved.devices[0],point=storage.saved.variables[0]
        first.autoConnect=true
        storage.saved.devices.push(Object.assign({},first,{id:"other",endpoint:"localhost:1503"}))
        Object.assign(point,{poll:true,period:200})
        storage.saved.variables.push(Object.assign({},point,{key:"b",deviceId:"other"}),
                                     Object.assign({},point,{key:"manual",address:"40002",poll:false}))
        const win=createTemporaryObject(desktopWindow,test)
        verify(!!win)
        compare(transport.calls,["connect d","connect other"])
        compare(transport.pollKeys,["a","b"])
        compare(transport.generation,work.variables.live.pollGeneration)
        const vars=findChild(win.contentItem,"variablesView")
        compare(vars.workspace,work.variables)
        transport.deviceStateChanged("d","online","")
        transport.deviceStateChanged("other","online","")
        win.showPage("variables")
        const now=Date.now()
        transport.pollResult("d","a",transport.generation,"1","",now)
        transport.pollResult("other","b",transport.generation,"2","",now)
        compare(vars.rowFor("a").lastReadValue,"1")
        compare(vars.rowFor("b").lastReadValue,"2")
        win.showPage("mes")
        transport.pollResult("d","a",transport.generation,"3","",now+200)
        compare(vars.rowFor("a").lastReadValue,"3")
        compare(transport.pollKeys,["a","b"])
        compare(storage.attempts,0)
        // An intentional empty plan must still stop both devices' polling.
        verify(work.variables.store.updateConfig("a",{poll:false}))
        compare(transport.pollKeys,["b"])
        verify(work.variables.store.updateConfig("b",{poll:false}))
        compare(transport.pollKeys,[])
    }
    function test_desktop_receipt_deduplicates_only_the_visible_dispatch(){
        const win=createTemporaryObject(desktopWindow,test)
        const toast=findChild(win.contentItem,"toastBanner"), bar=findChild(win.contentItem,"fieldOutcomeBar")
        win.showPage("mes")
        toast.dismiss()
        const before=work.logSequence
        const targets=[{name:"工站 A",key:"missing"}]
        work.workflow.runGroup(targets,"复位",++work.workflow.sequence)
        verify(bar.failed && bar.visible)
        verify(!toast.open)
        verify(work.logSequence>before && win.feedback.includes("工站 A"))
        work.workflow.notify("报警记录保存失败","ERR",0)
        verify(toast.open && toast.message.includes("报警记录"))
        verify(toast.y+toast.height<bar.mapToItem(win.contentItem,0,0).y)
        toast.dismiss()
        win.showPage("devices")
        work.workflow.runGroup(targets,"停止",++work.workflow.sequence)
        verify(!bar.visible && toast.open && toast.message.includes("停止"))
    }
    function test_remote_and_desktop_edits_leave_live_project_intact_when_save_fails(){
        const before=work.document(),next=Object.assign({},before.devices[0],{autoConnect:true,endpoint:"localhost:2502"})
        storage.error="模拟保存冲突"
        compare(act({kind:"configure",section:"devices",records:[next]}).error,storage.error)
        compare(act({kind:"configure",section:"variables",records:[Object.assign({},before.variables[0],{address:"40003"})]}).error,storage.error)
        compare(act({kind:"removeDevice",id:"d",confirmed:true}).error,storage.error)
        compare(act({kind:"connect",id:"d"}).error,storage.error)
        verify(!work.variables.store.updateConfig("a",{address:"40009"}))
        compare(work.saveTemplates([{id:"new"}]),storage.error)
        compare(work.saveLineRecords([{id:"l"}]),storage.error)
        compare(JSON.stringify(work.document()),JSON.stringify(before))
        compare(transport.calls.length,0)
        storage.error=""
        verify(act({kind:"configure",section:"devices",records:[next]}).ok)
        compare(storage.saved.devices[0].endpoint,"localhost:2502")
        compare(work.devicesData[0].endpoint,"localhost:2502")
        compare(transport.calls.join(","),"disconnect d,connect d")
    }
    function test_open_delete_confirmation_does_not_follow_a_replaced_point(){
        const prior=work.removalSnapshot(0)
        compare(prior.count,1)
        transport.deviceStateChanged("d","online","")
        compare(work.removalSnapshot(0).signature,prior.signature)
        verify(work.variables.store.updateConfig("a",{address:"40002"}))
        verify(work.deleteDevice(0,true,prior).includes("已变更"))
        compare(work.devicesData.length,1)
        compare(work.variables.rowFor("a").address,"40002")
        compare(transport.calls.length,0)
    }
    function test_delete_and_keep_orphans_survives_reopen(){
        verify(act({kind:"removeDevice",id:"d",confirmed:true,removeVariables:false}).ok)
        compare(work.devicesData.length,0)
        verify(storage.saved.variables[0].orphan)
        work.openProject()
        compare(work.variables.rowFor("a").device,-2)
    }
    function test_inflight_pulse_prevents_route_replacement_and_import(){
        transport.deviceStateChanged("d","online","")
        verify(work.variables.requestCommand("a","1",50))
        const token=transport.calls[0]
        const original=storage.saved
        verify(work.transitionProblem().includes("复位"))
        verify(!!act({kind:"removeDevice",id:"d",confirmed:true}).error)
        work.stagedImport={devices:[],variables:[],lines:[],templates:[]}
        work.importDocument()
        compare(work.devicesData.length,1);verify(storage.saved===original)
        transport.variableResult("d",token,"write","0","")
        compare(work.transitionProblem(),"")
        work.importDocument()
        compare(work.devicesData.length,0)
    }
    function test_batch_connection_stages_once_and_respects_all_pending_writes(){
        const second=Object.assign({},storage.saved.devices[0],{id:"e",name:"第二台",endpoint:"localhost:1503"})
        compare(work.updateDevices(storage.saved.devices.concat([second])),"")
        storage.attempts=0
        storage.error="工程只读"
        compare(work.connections([0,1],true),storage.error)
        compare(transport.calls.length,0)
        verify(work.devicesData.every(d=>!d.autoConnect))
        storage.error=""
        verify(act({kind:"batchConnection",ids:["d","e"],online:true,confirmed:true}).ok)
        compare(storage.attempts,2)
        compare(transport.calls.join(","),"connect d,connect e")
        verify(storage.saved.devices.every(d=>d.autoConnect))
        transport.deviceStateChanged("d","online","")
        verify(work.variables.requestCommand("a","1",50))
        verify(work.connections([1,0],false).includes("复位"))
        compare(storage.attempts,2)
        compare(transport.calls.length,3)
        transport.variableResult("d",transport.calls[2],"write","0","")
        compare(work.connections([0,1],false),"")
        compare(storage.attempts,3)
        verify(storage.saved.devices.every(d=>!d.autoConnect))
    }
    function test_resuming_remote_polling_requires_a_fresh_sample(){
        const store=work.variables.store
        store.update("a",{value:"17",lastReadValue:"17",lastReadAt:Date.now(),observedAt:Date.now()})
        const edited=Object.assign({},work.variables.exportConfig()[0],{poll:true})
        verify(act({kind:"configure",section:"variables",records:[edited]}).ok)
        verify(store.lookup("a").awaitingRead)
        verify(store.lookup("a").stale)
    }
    function test_reading_delta_is_opt_in_and_recovers_after_a_missed_refresh(){
        storage.saved.variables=["a","b","c","d"].map((key,i)=>({key,deviceId:"d",name:key,
            kind:"UInt16",address:String(40001+i),access:"RW"}))
        work.openProject()
        const read=(cursor,deltas)=>work.remoteRequest("state",{owner:"test",cursor,deltas})
        const first=read("",true)
        compare(first.readings.length,4)
        const sample=(key,value)=>{
            work.variables.live.applyReading(work.variables.store.lookup(key),value,"",Date.now(),true)
            work.variables.store.tableModel.flushNow()
        }
        sample("b","27")
        const one=read(first.cursor,true)
        verify(!one.readings && !!one.readingPatch,JSON.stringify(one))
        compare(one.readingPatch.length,1)
        compare(one.readingPatch[0].value,"27")
        compare(read(first.cursor,false).readings.length,4)
        sample("c","12")
        compare(read(one.cursor,true).readingPatch[0].key,"c")
        compare(read(first.cursor,true).readings.length,4)
    }
    function test_raw_delta_identical_packets_and_history(){
        storage.saved.devices[0].protocol="raw-tcp"
        storage.saved.variables.push({key:"rx",deviceId:"d",name:"接收",kind:"自由协议",address:"",access:"RAW"},
                                     {key:"b",deviceId:"d",name:"计数",kind:"UInt16",address:"40002",access:"RO"})
        work.openProject()
        const read=(cursor="")=>work.remoteRequest("state",{owner:"test",cursor,deltas:true})
        const store=work.variables.store
        const first=read()
        compare(first.readings[1].observedAt,0)
        verify(!("rawBytes" in first.readings[0]))
        const frame={value:"测试",observedAt:1710000000120,updated:"08:00:00",rawBytes:6,rawHex:false}
        store.update("rx",frame)
        store.tableModel.flushNow()
        const a=read(first.cursor)
        compare(a.readingPatch[0].rawBytes,6)
        compare(a.readingPatch[0].observedAt,frame.observedAt)
        store.update("rx",{observedAt:frame.observedAt+12})
        store.tableModel.flushNow()
        const b=read(a.cursor)
        compare(b.readingPatch.length,1)
        compare(b.readingPatch[0].observedAt,frame.observedAt+12)
        compare(b.readingPatch[0].value,frame.value)
        store.markDeviceOffline("d")
        store.tableModel.flushNow()
        const cached=read().readings.find(r=>r.key==="rx")
        verify(cached.stale)
        compare(cached.observedAt,frame.observedAt+12)
        compare(cached.value,frame.value)
        const config=work.document().variables.find(r=>r.key==="rx")
        verify(!("rawHex" in config) && !("value" in config) && !("rawBytes" in config))
    }
    function test_state_cursor_is_per_owner_and_tracks_log_deletion(){
        const read=(owner,cursor)=>work.remoteRequest("state",{owner:owner,cursor:cursor})
        const first=read("a","")
        verify(read("a",first.cursor).unchanged)
        const other=read("b",first.cursor)
        verify(!other.partial && !!other.config && other.cursor!==first.cursor)
        work.logOnly("测试读数","INF","本机")
        const delta=read("a",first.cursor)
        verify(delta.partial && !!delta.logs && !delta.config && !delta.readings)
        work.clearLogs()
        const cleared=read("a",delta.cursor)
        verify(cleared.partial && !!cleared.logs)
        compare(cleared.logs.length,0)
    }
    function test_template_application_uses_no_popup(){
        compare(work.saveTemplates([{id:"t",name:"面板",points:[["点1","UInt16",2,"只读","","40005","s",0]]}]),"")
        const preview=act({kind:"templatePreview",id:"t",device:"d"})
        verify(!preview.error,JSON.stringify(preview))
        const apply={kind:"templateApply",id:"t",device:"d",slots:preview.slots}
        storage.error="磁盘忙"
        compare(act(apply).error,storage.error)
        compare(work.variables.variableRows.length,1)
        storage.error=""
        verify(act(apply).ok)
        compare(work.variables.variableRows.length,2)
        compare(storage.saved.variables.length,2)
    }
}
