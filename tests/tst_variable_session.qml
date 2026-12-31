import QtQuick
import QtQuick.Controls
import QtTest
import Workbench.Test
import Workbench.Theme
import Workbench.Domain
import Workbench.Devices
import Workbench.Variables
import "../qml/Workbench/Domain/WebExchange.js" as Exchange
import "../qml/Workbench/Domain/BindingCatalog.js" as Bindings

TestCase {
    id: test
    name: "VariableSession"
    when: windowShown
    property var routes: [{id:"line",online:true,endpoint:"localhost:1502",protocol:"modbus-tcp",order:"ABCD"}]

    // Inject the same C++ pulse state machine used by FieldService, with a deterministic wire.
    FieldScheduler {
        id: scheduler
        onWriteRequested:(id,token,row,value)=>transport.writeVariable(id,token,row,value)
        onVariableResult:(id,token,op,value,error)=>transport.variableResult(id,token,op,value,error)
        onPulseNotice:(id,token,message)=>transport.pulseNotice(id,token,message)
    }
    QtObject {
        id: transport
        signal pulseNotice(string id,string token,string message)
        function pulseVariable(id,token,row,value,ms) {scheduler.pulse(id,token,row,value,ms)}
        onDeviceStateChanged:(id,state,message)=>scheduler.linkState(id,state)
        property var calls: []
        signal deviceStateChanged(string id,string state,string message)
        signal variableResult(string id,string token,string operation,string value,string error)
        signal rawStateChanged(string id,string token,bool active,string error)
        signal rawFrame(string id,string token,string text,string hex,int bodyBytes)
        signal rawSent(string id,string token,int count,string error)
        function sharesTransport(first,second) {
            return [first,second].every(id=>id==="line" || id==="neighbor")
        }
        function record(type,id,token,addr,value) {
            calls = calls.concat([{type:type,id:id,token:token,addr:addr,value:value}])
        }
        function readVariable(id,token,row) {record("read",id,token,row.address,"")}
        function writeVariable(id,token,row,value) {record("write",id,token,row.address,value)}
        function startRaw(id,token,row) {record("start",id,token,"","")}
        function stopRaw(id,token) {record("stop",id,token,"","")}
        function sendRaw(id,token,value,isHex) {record("send",id,token,"",value)}
    }
    VarWorkingSet {id: points; devices:test.routes; onConfigurationChanged: session.invalidate()}
    VarLiveSession {id:session;store:points;runtime:transport;devices:test.routes}
    TaskJournal {id:audit}
    SignalSpy {id:notices;target:session;signalName:"notice"}
    SignalSpy {id:samples;target:session;signalName:"readingApplied"}
    Component {
        id:fieldWindow
        ApplicationWindow {
            visible:true;width:1000;height:640
            WorkbenchTheme {id:colors;themeId:"dark"}
            DevicePage {
                id:cards;objectName:"cards";theme:colors;anchors.fill:parent;visible:false
                property int requests:0
                property var requestedIndices:[]
                onConnectionRequested:(indices,online)=>{requests++;requestedIndices=indices}
            }
            VariablesView {
                objectName:"vars";anchors.fill:parent;theme:colors
                workspace:VariableWorkspace {runtime:transport;devices:cards.devices}
            }
        }
    }
    function record(key,kind,address) {
        return {key:key,deviceId:"line",name:key,kind:kind,address:address,access:kind==="自由协议"?"RAW":"RW",poll:false,period:200}
    }
    function init() {
        scheduler.linkState("line","offline")
        scheduler.linkState("line","online")
        scheduler.manualRead("line","verify-zero",{kind:"UInt16",address:"40002"})
        scheduler.complete("line","verify-zero","read","0","")
        session.reset()
        points.load([record("speed","Int16","40001"),record("start","UInt16","40002"),record("raw","自由协议","")])
        transport.calls=[];notices.clear();samples.clear()
    }
    function acknowledge(index,value,error) {
        const call=transport.calls[index]
        scheduler.complete(call.id,call.token,call.type,value,error||"")
    }
    function test_close_and_import_wait_for_pulse_completion() {
        verify(session.request(points.lookup("start"),"write","1",true,30))
        verify(session.transitionProblem("line").includes("复位"))
        acknowledge(0,"1")
        verify(session.transitionProblem().includes("复位"))
        tryVerify(()=>transport.calls.length===2)
        verify(session.transitionProblem().includes("复位"))
        acknowledge(1,"0")
        compare(session.transitionProblem(),"")
    }
    function test_two_writers_and_failed_receipt() {
        session.journal=audit
        const speed=points.lookup("speed"), key=session.wireSignature(speed)
        verify(session.request(speed,"write","13",true,0,null,{id:"A",name:"扩展 A"}))
        verify(session.request(speed,"write","14",true,0,null,{id:"B",name:"扩展 B"}))
        compare(transport.calls.length,1)
        transport.variableResult("line",transport.calls[0].token,"write","13","")
        compare(audit.lastWrite(key).project,"A")
        tryVerify(()=>transport.calls.length===2)
        transport.variableResult("line",transport.calls[1].token,"write","","timeout")
        compare(audit.lastWrite(key).project,"A")
        verify(audit.lastTask("B").failed)
        verify(session.request(speed,"write","15",true))
        transport.variableResult("line",transport.calls[2].token,"write","15","")
        compare(audit.lastWrite(key).source,"本机手动")
        compare(audit.lastWrite(key).input,"15")
        points.updateConfig("speed",{address:"40033"})
        verify(!audit.lastWrite(session.wireSignature(points.lookup("speed"))))
        session.journal=null
    }
    function test_fifo_pulse_and_pending_terminal() {
        verify(session.request(points.lookup("start"),"write","1",false,100))
        verify(!session.request(points.lookup("start"),"write","1",false,100))
        verify(session.request(points.lookup("speed"),"write","2",false))
        verify(session.request(points.lookup("speed"),"write","3",false))
        verify(session.beginRaw(points.lookup("raw")))
        wait(130);compare(transport.calls.length,1)
        acknowledge(0,"1")
        // Even an edit while the pulse is active must reset its original address.
        points.updateConfig("start",{address:"40099"})
        wait(20);compare(transport.calls.length,1)
        tryVerify(()=>transport.calls.length===2)
        compare(transport.calls[1].addr,"40002");compare(transport.calls[1].value,"0")
        acknowledge(1,"0");tryVerify(()=>transport.calls.length===3);compare(transport.calls[2].value,"2")
        acknowledge(2,"2");tryVerify(()=>transport.calls.length===4);compare(transport.calls[3].value,"3")
        acknowledge(3,"3");tryVerify(()=>transport.calls.length===5);compare(transport.calls[4].type,"start")
        transport.rawStateChanged("line",transport.calls[4].token,true,"")
        transport.rawFrame("line",transport.calls[4].token,"first","66 69 72 73 74",5)
        transport.rawFrame("line",transport.calls[4].token,"last","6C 61 73 74",4);compare(points.lookup("raw").value,"last")
        compare(points.lookup("start").value,"")
    }
    function test_mes_receipt_follows_real_ack_and_rejects_revoked_queued_commands() {
        const events=[]
        const pulse=error=>events.push("pulse:"+error)
        verify(session.request(points.lookup("start"),"write","1",true,45,pulse))
        const revoked=error=>events.push("revoked:"+error)
        revoked.valid=()=>false
        verify(session.request(points.lookup("speed"),"write","4",true,0,revoked))
        compare(events.length,0)
        acknowledge(0,"1");compare(events.length,0)
        tryVerify(()=>transport.calls.length===2);compare(transport.calls[1].value,"0")
        acknowledge(1,"0");tryCompare(events,"length",2)
        compare(events[0],"pulse:");verify(events[1].startsWith("revoked:") && events[1]!=="revoked:")
        compare(transport.calls.length,2)
        verify(session.request(points.lookup("speed"),"write","3",true,0,error=>events.push(error)))
        transport.deviceStateChanged("line","offline","")
        compare(events.length,3);verify(events[2]!=="")
        acknowledge(2,"3");compare(events.length,3)
    }
    function test_disconnect_drops_reset_and_ignores_late_results() {
        verify(session.request(points.lookup("start"),"write","1",false,80));acknowledge(0,"1")
        transport.deviceStateChanged("line","offline","")
        transport.deviceStateChanged("line","online","");wait(110)
        compare(transport.calls.length,1)
        verify(notices.signalArguments.some(args=>args[0].includes("复位未确认")))
        verify(session.request(points.lookup("speed"),"read","",false))
        const old=transport.calls[1].token
        points.updateConfig("speed",{address:"40042"});points.updateConfig("speed",{address:"40001"})
        transport.variableResult("line",old,"read","123","")
        compare(points.lookup("speed").value,"")
        verify(session.request(points.lookup("speed"),"read","",false));acknowledge(2,"456")
        compare(points.lookup("speed").value,"456")
    }
    function test_concurrent_reads_coalesce_single_wire_frame() {
        const received = []
        verify(session.request(points.lookup("speed"), "read", "", true, 0, e => received.push("a:" + e)))
        verify(session.request(points.lookup("speed"), "read", "", true, 0, e => received.push("b:" + e)))
        verify(session.request(points.lookup("speed"), "read", "", true, 0, e => received.push("c:" + e)))
        // Only ONE physical wire request is emitted for all three concurrent readers.
        compare(transport.calls.length, 1)
        acknowledge(0, "777")
        compare(points.lookup("speed").value, "777")
        compare(received.length, 3)
        compare(received.join(","), "a:,b:,c:")
    }
    function test_extension_reads_each_publish_a_manual_sample_with_polling_off() {
        const point=points.lookup("speed"), replies=[]
        verify(!point.poll)
        const read=()=>session.readOnce(point,(error,value)=>replies.push(error||value))
        const manual=()=>session.request(point,"read","",true)
        verify(manual());verify(read());verify(read());verify(read());verify(manual())
        compare(transport.calls.length,1)
        acknowledge(0,"10")
        for(const [index,value] of [[1,"11"],[2,"12"],[3,""]]){
            tryVerify(()=>transport.calls.length===index+1)
            compare(transport.calls[index].type,"read")
            acknowledge(index,value,value?"":"超时")
            compare(point.lastReadValue,value||"12")
            compare(point.error,!value)
            compare(!!point.lastReadAt,!!value)
            compare(samples.count,index+1)
            compare(samples.signalArguments[index][4],false)
            verify(!point.poll)
        }
        compare(replies,["11","12","超时"])
        tryVerify(()=>transport.calls.length===5)
        acknowledge(4,"14")
        compare(point.lastReadValue,"14")
        compare(samples.count,5)
        verify(!point.error)
    }
    function test_extension_read_during_poll_and_address_change() {
        verify(points.updateConfig("speed",{poll:true}))
        const point=points.lookup("speed"), replies=[]
        const read=()=>session.readOnce(point,(error,value)=>replies.push([error,value]))
        verify(read())
        session.applyReading(point,"17","",Date.now(),true,true)
        acknowledge(0,"18")
        compare(replies,[["","18"]])
        compare(point.lastReadValue,"18")
        compare(samples.count,2)
        compare(samples.signalArguments.map(args=>args[4]),[true,false])
        verify(read());verify(read())
        verify(points.updateConfig("speed",{address:"40022"}))
        acknowledge(1,"19")
        compare(replies.length,3)
        verify(replies.slice(1).every(([error,value])=>error && value===""))
        compare(transport.calls.length,2)
        compare(points.lookup("speed").lastReadValue,"")
        compare(samples.count,2)
    }
    function test_write_separates_reads_and_callbacks_observe_committed_value() {
        const speed=points.lookup("speed"), values=[]
        const read=()=>session.request(speed,"read","",true,0,e=>values.push(e||points.lookup("speed").value))
        verify(read())
        verify(session.request(speed,"write","42",true))
        verify(read());verify(read())
        acknowledge(0,"12")
        compare(values.join(","),"12")
        tryVerify(()=>transport.calls.length===2)
        compare(transport.calls[1].type,"write")
        acknowledge(1,"42")
        tryVerify(()=>transport.calls.length===3)
        compare(transport.calls[2].type,"read")
        acknowledge(2,"42")
        compare(values.join(","),"12,42,42")
    }
    function test_readdress_completes_waiters_and_never_reuses_invalid_read() {
        const results=[]
        const read=key=>session.request(points.lookup(key),"read","",true,0,e=>results.push(e))
        verify(read("speed")); verify(read("start"));verify(read("start"))
        points.updateConfig("start",{address:"40003"})
        compare(results.length,2);verify(results.every(e=>!!e))
        points.updateConfig("speed",{address:"40004"})
        verify(read("speed"));acknowledge(0,"101")
        tryVerify(()=>transport.calls.length===2)
        compare(transport.calls[1].addr,"40004")
        acknowledge(1,"8")
        compare(results.length,4);verify(!!results[2]);compare(results[3],"")
        compare(points.lookup("speed").value,"8")
    }
    function test_long_period_does_not_go_stale_between_polls() {
        points.updateConfig("speed",{period:30000,poll:true})
        const now=Date.now()
        points.update("speed",{observedAt:now,lastReadAt:now,awaitingRead:false})
        points.refreshAges(now+29999,routes)
        verify(!points.lookup("speed").stale)
        points.refreshAges(now+90001,routes)
        verify(points.lookup("speed").stale)
    }
    function test_reconnect_requires_a_new_read_or_raw_frame() {
        verify(session.request(points.lookup("speed"),"read","",false))
        acknowledge(0,"347")
        transport.deviceStateChanged("line","reconnecting","")
        compare(points.lookup("speed").age,"离线")
        verify(points.tableModel.readingOf("speed").awaitingRead)
        verify(points.tableModel.readingOf("raw").awaitingRead)
        transport.deviceStateChanged("line","online","")
        session.lastAgeTick=0;session.pump()
        compare(points.lookup("speed").value,"347")
        verify(points.lookup("speed").stale)
        compare(points.lookup("speed").age,"等待读取")
        compare(points.lookup("raw").age,"等待报文")
        compare(transport.calls.length,1)
        verify(session.request(points.lookup("speed"),"write","12",false))
        acknowledge(1,"12")
        verify(points.lookup("speed").stale)
        verify(session.request(points.lookup("speed"),"read","",false))
        acknowledge(2,"","超时")
        session.lastAgeTick=0;session.pump()
        verify(points.lookup("speed").stale)
        verify(session.request(points.lookup("speed"),"read","",false))
        acknowledge(3,"352")
        compare(points.lookup("speed").value,"352")
        verify(!points.lookup("speed").stale)
        verify(session.beginRaw(points.lookup("raw")))
        const token=transport.calls[4].token
        transport.rawStateChanged("line",token,true,"")
        transport.rawFrame("line",token,"new","6E 65 77",3)
        compare(points.lookup("raw").value,"new")
        verify(!points.lookup("raw").stale)
    }
    function test_reset_retries_once_and_survives_auto_reconnect() {
        verify(session.request(points.lookup("start"),"write","1",false,40));acknowledge(0,"1")
        tryVerify(()=>transport.calls.length===2)
        compare(transport.calls[1].value,"0")
        acknowledge(1,"","通讯超时")
        // The failed reset is written once more.
        tryVerify(()=>transport.calls.length===3)
        compare(transport.calls[2].addr,"40002");compare(transport.calls[2].value,"0")
        acknowledge(2,"","通讯超时")
        wait(300);compare(transport.calls.length,3)
        verify(notices.signalArguments.some(args=>args[0].includes("复位未确认")))
        // A second request stays inhibited until a fresh zero is measured.
        session.request(points.lookup("start"),"write","1",false,40)
        compare(transport.calls.length,3)
        scheduler.manualRead("line","verify-zero",points.lookup("start"))
        scheduler.complete("line","verify-zero","read","0","")
        // A drop during the pulse keeps the reset for the automatic reconnect.
        verify(session.request(points.lookup("start"),"write","1",false,5000));acknowledge(3,"1")
        transport.deviceStateChanged("line","reconnecting","远端已断开连接")
        transport.deviceStateChanged("line","connecting","")
        wait(80);compare(transport.calls.length,4)
        transport.deviceStateChanged("line","online","")
        tryVerify(()=>transport.calls.length===5)
        compare(transport.calls[4].addr,"40002");compare(transport.calls[4].value,"0")
        acknowledge(4,"0")
        verify(notices.signalArguments.some(args=>args[0].includes("补发")))
        // An operator disconnect while waiting for the reconnect drops it.
        verify(session.request(points.lookup("start"),"write","1",false,5000));acknowledge(5,"1")
        transport.deviceStateChanged("line","reconnecting","")
        transport.deviceStateChanged("line","offline","")
        transport.deviceStateChanged("line","online","")
        wait(120);compare(transport.calls.length,6)
    }
    function test_raw_owners_and_late_replies(){
        const original=routes
        try {
            routes=original.concat(["neighbor","other"].map(id=>Object.assign({},original[0],{id})))
            points.load(["line","neighbor","other"].map(id=>Object.assign(record(id,"自由协议",""),{deviceId:id})))
            const sdk={owner:"Collector"}
            verify(session.beginRaw(points.lookup("line"),sdk))
            verify(!session.beginRaw(points.lookup("neighbor")))
            verify(session.beginRaw(points.lookup("other")))
            const old=session.rawChannels.get("line")
            const manual=session.terminal
            transport.rawStateChanged("line",old.token,true,"")
            transport.rawStateChanged("other",manual.token,true,"")
            session.endRaw(old)
            transport.rawStateChanged("line",old.token,false,"")
            verify(session.beginRaw(points.lookup("line"),sdk))
            const fresh=session.rawChannels.get("line")
            transport.rawStateChanged("line",fresh.token,true,"")
            transport.rawStateChanged("line",old.token,false,"late")
            transport.rawFrame("line",old.token,"stale","",5)
            verify(points.lookup("line").value!=="stale")
            compare(session.rawChannels.get("line").token,fresh.token)
            compare(session.terminal.token,manual.token)
            session.endRaw()
            transport.rawStateChanged("other",manual.token,false,"")
            verify(!session.terminal)
            compare(session.rawChannels.size,1)
        } finally {
            session.reset()
            routes=original
        }
    }
    function test_shared_capture_waits_for_peer_pulse() {
        const original=routes
        try {
            routes=original.concat([Object.assign({},original[0],{id:"neighbor"})])
            const raw=Object.assign(record("peer-raw","自由协议",""),{deviceId:"neighbor"})
            points.load([record("start","UInt16","40002"),raw])
            verify(session.request(points.lookup("start"),"write","1",false,35))
            verify(!session.beginRaw(points.lookup("peer-raw")))
            acknowledge(0,"1")
            verify(!session.beginRaw(points.lookup("peer-raw")))
            tryVerify(()=>transport.calls.length===2)
            compare(transport.calls[1].value,"0")
            acknowledge(1,"0")
            verify(session.beginRaw(points.lookup("peer-raw")))
            compare(transport.calls[2].id,"neighbor")
            verify(!session.request(points.lookup("start"),"write","1",false,35))
            transport.rawStateChanged("neighbor",transport.calls[2].token,true,"")
            session.endRaw()
            transport.rawStateChanged("neighbor",transport.calls[2].token,false,"")
            verify(session.request(points.lookup("start"),"read","",false))
        } finally {
            session.reset()
            routes=original
        }
    }
    function test_configuration_has_no_measurements_and_uses_route_ids() {
        points.update("speed",{value:"12",age:"0.2s",error:false,observedAt:1})
        const configs=points.rows.map(row=>points.configOf(row))
        verify(configs.every(r=>r.deviceId==="line" && !("device" in r) && !("value" in r) && !("observedAt" in r) && !("error" in r)))
        // C++ project data can expose an array-like QVariantList instead of a JavaScript Array.
        points.load({0:configs[0],length:1})
        compare(points.rows.length,1);compare(points.rows[0].key,"speed")
        points.load(configs.concat([record("var21","UInt64","40009")]))
        compare(points.lookup("speed").value,"")
        const key=points.save(0,{name:"next",address:"40010",kind:"UInt16",access:"RO"})
        verify(key.startsWith("var-"));verify(!!points.lookup("var21"))
        const first=points.save(0,{name:"first",address:"40011",kind:"Int16"})
        verify(first.startsWith("var-"))
        points.remove(first)
        points.load(configs)
        const second=points.save(0,{name:"second",address:"40011",kind:"Int16"})
        verify(second.startsWith("var-") && second!==first)
        compare(points.formatInput("UInt64","18446744073709551615",0).value,"18446744073709551615")
        verify(!!points.formatInput("UInt64","18446744073709551616",0).error)
    }
    function test_empty_project_and_deleted_keys_stay_empty_after_restart() {
        points.load([])
        compare(points.rows.length,0)
        const key=points.save(0,{name:"新增",address:"40001",kind:"Int16",access:"RO"})
        compare(points.lookup(key).value,"");compare(points.lookup(key).observedAt,0)
        points.remove(key);points.load(points.rows.map(r=>points.configOf(r)))
        compare(points.rows.length,0)
        points.applyTemplateRows(0,{id:"tpl",name:"模板"},[{id:"s",name:"模板变量",address:"40002",kind:"UInt16",access:"RO",byteLength:2}])
        const point=points.rows[0]
        verify(point.key!==key);compare(point.value,"");compare(point.lastReadAt,0)
    }
    function test_no_transport_or_offline_route_cannot_generate_a_reading() {
        const old=routes
        try {
            routes=[Object.assign({},old[0],{online:false})]
            const row=points.lookup("speed")
            verify(!session.request(row,"read","",true))
            verify(!session.request(row,"write","77",true))
            verify(!session.beginRaw(points.lookup("raw")))
            routes=old;session.runtime=null
            verify(!session.request(row,"read","",true))
            verify(!session.request(row,"write","77",true))
            verify(!session.beginRaw(points.lookup("raw")))
            compare(transport.calls.length,0);compare(points.lookup("speed").value,"")
        } finally { session.runtime=transport;routes=old }
    }
    function test_reading_requires_a_matching_read_result() {
        const cfg=Object.assign(record("speed","Int16","40001"),{value:"123",lastReadValue:"123",observedAt:100,updated:"12:00:00"})
        points.load([cfg])
        compare(points.lookup("speed").value,"");compare(points.lookup("speed").observedAt,0)
        verify(session.request(points.lookup("speed"),"read","",false))
        const call=transport.calls[0]
        transport.variableResult(call.id,call.token,"write","99","")
        compare(points.lookup("speed").value,"")
        acknowledge(0,"10")
        const observed=points.lookup("speed").observedAt
        verify(session.request(points.lookup("speed"),"write","55",false))
        acknowledge(1,"55")
        compare(points.lookup("speed").value,"10");compare(points.lookup("speed").observedAt,observed)
    }
    function test_toolbar_order_and_readout_geometry() {
        const win=createTemporaryObject(fieldWindow,test,{width:1380,height:740})
        const vars=findChild(win,"vars"), item=name=>findChild(vars,name)
        findChild(win,"cards").devices=[Object.assign({},routes[0],{name:"上板机",online:false})]
        const note="产量 <PLC> & 计数说明 ".repeat(50)
        vars.workspace.loadConfig([Object.assign(record("产量","Int32","400001"),{unit:"pcs",note})])
        const count=item("variableCount"), batch=item("variableBatchRead"), apply=item("variableTemplateApply")
        const card=item("variableReadout"), reading=item("variableReading"), unit=item("variableReadingUnit")
        const baseline=text=>text.mapToItem(card,0,text.baselineOffset).y
        const right=control=>control.mapToItem(vars,control.width,0).x
        const aligned=()=>Math.abs(baseline(unit)-baseline(reading))<1 && !unit.truncated
            && right(unit)<right(card) && right(reading)<right(unit)-unit.width
        tryCompare(count,"text","1 个变量")
        tryVerify(()=>right(count)<160 && right(batch)>win.width/2 && Math.abs(right(apply)-(win.width-15))<2)
        verify(!batch.primary)
        compare(reading.text,"—")
        compare(unit.text,"pcs")
        verify(reading.font.pixelSize>28)
        tryVerify(aligned)
        const list=item("variableList")
        tryVerify(()=>!!list.itemAtIndex(0))
        const row=list.itemAtIndex(0)
        const tip=findChild(row,"variableRowTip_产量")
        compare(tip.note,note.trim())
        compare(item("variableFullNote").text,note)
        verify(item("variableFullNote").readOnly)
        verify(!item("variableListLeadingEdge").visible && !item("variableListTrailingEdge").visible)
        win.width=965
        vars.store.update("产量",{value:"1234567890"})
        tryCompare(reading,"text","1234567890")
        tryVerify(()=>aligned() && !reading.truncated && card.width<225)
        vars.store.update("产量",{value:"长错误信息".repeat(15),error:true})
        tryVerify(()=>!unit.visible && reading.truncated && right(reading)<right(card))
        tryCompare(tip,"unitText","")
        tryCompare(tip,"readingText","长错误信息".repeat(15))
        compare(item("variableFullValue").text,"长错误信息".repeat(15))
        win.width=580
        tryVerify(()=>item("compactRoutePicker").visible && !item("variableToolbar").overflow)
        vars.canConfigure=false
        vars.canOperate=false
        tryVerify(()=>!apply.visible && !batch.enabled && Math.abs(right(batch)-(win.width-15))<2)
        item("variableSearch").text="无匹配"
        tryCompare(count,"text","0 个变量")
    }

    function test_status_filters_and_compact_table() {
        const win=createTemporaryObject(fieldWindow,test,{width:1060,height:700})
        const cards=findChild(win,"cards"), vars=findChild(win,"vars")
        cards.devices=[Object.assign({},routes[0],{name:"甲",online:false}),Object.assign({},routes[0],{id:"second",name:"乙",online:false})]
        vars.workspace.loadConfig([Object.assign(record("速度","Int16","400001"),{poll:true}),
                                  Object.assign(record("长度","Int16","400002"),{deviceId:"second"})])
        vars.deviceIndex=0
        const list=findChild(vars,"variableList"), columns=findChild(vars,"variableColumns")
        const search=findChild(vars,"variableSearch")
        tryCompare(list,"count",1)
        waitForRendering(list)
        verify(columns.contentWidth<=columns.width)
        const row=list.itemAtIndex(0)
        verify(row.poll)
        compare(row.freshness,"离线")
        compare(vars.detailOf(-1),"0 / 2 台在线")
        compare(vars.routeColor(-1),vars.theme.muted)
        cards.devices=[Object.assign({},cards.devices[0],{online:true}),cards.devices[1]]
        tryCompare(row,"freshness","待读取")
        compare(vars.detailOf(-1),"1 / 2 台在线")
        compare(vars.routeColor(-1),vars.theme.amber)
        cards.devices=[cards.devices[0],Object.assign({},cards.devices[1],{online:true})]
        tryCompare(vars,"onlineCount",2)
        compare(vars.routeColor(-1),vars.theme.green)
        vars.store.update("速度",{lastReadAt:Date.now(),age:"0.2s",value:"99",awaitingRead:false,stale:false})
        tryCompare(row,"freshness","0.2s")
        vars.store.update("长度",{error:true})
        vars.filterMode="error"
        tryCompare(list,"count",0)
        search.text="未找到"
        const reset=findChild(vars,"variableResetFilters")
        waitForRendering(reset)
        mouseClick(reset)
        tryCompare(list,"count",1)
        compare(search.text,"")
        compare(vars.filterMode,"all")
        search.text="速度"
        mouseClick(findChild(vars,"variableSearchClear"))
        compare(search.text,"")
        verify(search.activeFocus)
        search.text="400001"
        keyClick(Qt.Key_Escape)
        compare(search.text,"")
    }
    function test_poll_toggle_keeps_scroll_and_selection() {
        const win=createTemporaryObject(fieldWindow,test,{width:1280,height:800})
        const cards=findChild(win,"cards"), vars=findChild(win,"vars")
        cards.devices=[Object.assign({},routes[0],{name:"现场设备",station:"1",online:false})]
        const rows=[]
        for(let i=0;i<1000;i++)
            rows.push(Object.assign(record("点位"+i,"Int16",String(400001+i)),{poll:i!==750}))
        vars.deviceIndex=0
        vars.workspace.loadConfig(rows)
        const list=findChild(vars,"variableList")
        const search=findChild(vars,"variableSearch")
        search.text="点位"
        tryCompare(list,"count",1000)
        waitForRendering(list)
        const above=findChild(list,"variableListLeadingEdge"), below=findChild(list,"variableListTrailingEdge")
        tryVerify(()=>!above.visible && below.visible)
        vars.selectRow("点位749")
        list.positionViewAtIndex(750,ListView.Center)
        list.contentY+=9
        tryVerify(()=>!!list.itemAtIndex(750))
        tryVerify(()=>above.visible && below.visible)
        const offset=list.contentY-list.originY
        verify(offset>list.height)
        for (const enabled of [true,false,true]) {
            mouseClick(findChild(list.itemAtIndex(750),"variablePollButton"))
            compare(vars.rowFor("点位750").poll,enabled)
            wait(50)
            compare(list.contentY-list.originY,offset)
            compare(list.itemAtIndex(750).poll,enabled)
            compare(vars.currentKey,"点位749")
            compare(search.text,"点位")
        }

        // Turning off the selected row in the polling filter removes only that row.
        vars.filterMode="polling"
        vars.selectRow("点位750")
        list.positionViewAtIndex(750,ListView.Center)
        tryVerify(()=>!!list.itemAtIndex(750))
        const filteredOffset=list.contentY-list.originY
        mouseClick(findChild(list.itemAtIndex(750),"variablePollButton"))
        tryCompare(list,"count",999)
        wait(50)
        compare(list.contentY-list.originY,filteredOffset)
        compare(list.itemAtIndex(750).key,"点位751")
        compare(vars.currentKey,"点位751")

        // A failed save leaves the last row in place. Removing it then selects the previous row.
        vars.selectRow("点位999")
        list.positionViewAtEnd()
        tryVerify(()=>!!list.itemAtIndex(998))
        tryVerify(()=>above.visible && !below.visible)
        const lastButton=findChild(list.itemAtIndex(998),"variablePollButton")
        vars.workspace.commitConfig=()=>"保存失败"
        mouseClick(lastButton)
        compare(vars.store.saveError,"保存失败")
        compare(vars.currentKey,"点位999")
        compare(list.count,999)
        verify(vars.rowFor("点位999").poll)
        vars.workspace.commitConfig=null
        mouseClick(lastButton)
        tryCompare(list,"count",998)
        compare(vars.currentKey,"点位998")
        tryVerify(()=>list.atYEnd && list.contentY-list.originY>list.height)
        compare(transport.calls.length,0)
    }
    function test_offline_write_draft_survives_reconnect_without_sending() {
        const win=createTemporaryObject(fieldWindow,test,{width:1280,height:800})
        win.requestActivate()
        const cards=findChild(win,"cards"), vars=findChild(win,"vars")
        cards.devices=[Object.assign({},test.routes[0],{name:"现场设备",station:"1",online:false})]
        vars.workspace.loadConfig([record("speed","Int16","40001"),record("pressure","UInt16","40002"),
            Object.assign(record("status","Bool","1"),{access:"RO"})])
        vars.selectRow("speed")
        const input=findChild(vars,"variableWriteInput"), write=findChild(vars,"variableWriteButton")
        tryCompare(input,"visible",true)
        verify(input.enabled && !write.enabled)
        tryVerify(()=>win.active && input.width>0 && input.height>0)
        waitForRendering(input)
        mouseClick(input);tryCompare(input,"activeFocus",true)
        keyClick(Qt.Key_4);keyClick(Qt.Key_2);keyClick(Qt.Key_Return)
        compare(input.text,"42");compare(transport.calls.length,0)
        vars.selectRow("pressure");compare(input.text,"")
        vars.selectRow("status");verify(!input.visible && !write.enabled)
        vars.selectRow("speed");compare(input.text,"42")
        cards.devices=[Object.assign({},cards.devices[0],{online:true})]
        transport.deviceStateChanged("line","online","")
        tryCompare(write,"enabled",true)
        compare(input.text,"42");compare(transport.calls.length,0)
        mouseClick(write)
        tryCompare(transport.calls,"length",1)
        compare(transport.calls[0].type,"write");compare(transport.calls[0].addr,"40001");compare(transport.calls[0].value,"42")
        acknowledge(0,"42")
    }
    function test_device_diagnostics_read_only_and_live(){
        const win=createTemporaryObject(fieldWindow,test,{width:760,height:520})
        const cards=findChild(win,"cards")
        cards.canOperate=false
        cards.canConfigure=false
        cards.devices=[Object.assign({},routes[0],{name:"相机",protocol:"raw-tcp"})]
        cards.runtime={diagnostics:{line:{pulseWarning:"脉冲待核对"}}}
        const summary=findChild(cards,"devDiagnostics0")
        const dialog=findChild(cards,"devDiagnosticsDialog")
        compare(summary.warning,"脉冲待核对")
        summary.clicked()
        tryCompare(dialog,"opened",true)
        compare(dialog.stats,null)
        cards.runtime={diagnostics:{line:{frames:25,p95:1.5,timeoutRate:0,errors:0}}}
        compare(summary.warning,"")
        compare(dialog.stats.frames,25)
        compare(cards.metric(dialog.stats.p95,1," ms"),"1.5 ms")
        compare(cards.metric(-1,1," ms"),"—")
        dialog.close()
        tryCompare(dialog,"visible",false)
        compare(cards.requests,0)
    }
    function test_direct_tcp_editors_and_pack_roundtrip(){
        const win=createTemporaryObject(fieldWindow,test,{width:1100,height:800})
        const cards=findChild(win,"cards"),vars=findChild(win,"vars")
        const profiles={
            "mitsubishi-mc":{modes:["tcp"],port:5000,order:"CDAB",direct:true},
            "omron-fins":{modes:["tcp"],port:9600,order:"CDAB",direct:true},
            "opc-ua":{modes:["tcp"],port:4840,order:"ABCD",direct:true,opcUa:true}
        }
        cards.runtime={protocolOptions:profiles}
        cards.protocols=Object.keys(profiles)
        cards.commitRecords=function(records){cards.devices=records;return ""}
        const dialog=findChild(cards,"devDialog")
        for(const protocol of cards.protocols){
            const profile=profiles[protocol]
            cards.edit(-1)
            tryCompare(dialog,"opened",true)
            const item=name=>findChild(dialog.contentItem,name)
            item("devName").text=protocol
            const picker=item("devProtocol")
            picker.currentIndex=cards.protocols.indexOf(protocol)
            picker.activated(picker.currentIndex)
            verify(!item("devStation").visible)
            verify(!item("devTransport").visible)
            compare(item("devByteOrder").visible,!profile.opcUa)
            compare(item("devByteOrder").currentText,profile.order)
            item("devHost").text=profile.opcUa?"opc.tcp://localhost/UA/Line":"localhost"
            verify(cards.endpointReady)
            cards.save()
            tryCompare(dialog,"visible",false)
            const d=cards.devices[cards.devices.length-1]
            compare(d.endpoint,"localhost:"+profile.port+(profile.opcUa?"/UA/Line":""))
            compare(d.station,"1")
            compare(d.order,profile.order)
            const pack=Exchange.exportDevice(d,profiles)
            compare(pack.Address,"localhost")
            compare(pack.Port,profile.port)
            if(profile.opcUa)compare(pack.EndpointPath,"/UA/Line")
            compare(Exchange.device(Exchange.fields(pack),profiles).endpoint,d.endpoint)
        }
        cards.edit(2)
        tryCompare(dialog,"opened",true)
        compare(findChild(dialog.contentItem,"devHost").text,"localhost/UA/Line")
        compare(findChild(dialog.contentItem,"devTcpPort").text,"4840")
        dialog.close()
        tryCompare(dialog,"visible",false)
        const editor=findChild(vars,"variableEditor")
        editor.runtime=cards.runtime
        editor.showFor(null,true,2)
        tryCompare(editor,"opened",true)
        verify(!findChild(editor.contentItem,"variableType").model.includes("自由协议"))
        const v=record("temp","Float","ns=2;s=Temperature")
        compare(Exchange.variable(Exchange.fields(Exchange.exportVariable(v))).address,v.address)
        editor.close()
    }
    function test_bit_write_mode_is_per_device_and_survives_transfer(){
        const win=createTemporaryObject(fieldWindow,test,{width:1100,height:800})
        const cards=findChild(win,"cards")
        cards.protocols=["modbus-tcp","raw-tcp"]
        cards.devices=[Object.assign({},routes[0],{name:"一号",station:"1"}),
                       Object.assign({},routes[0],{id:"two",name:"二号",endpoint:"localhost:1503",station:"1"})]
        cards.commitRecords=function(records){cards.devices=records;return ""}
        const before=Bindings.routeSignature(cards.devices[1])
        cards.edit(1)
        const dialog=findChild(cards,"devDialog")
        tryCompare(dialog,"opened",true)
        const mode=findChild(dialog.contentItem,"devBitWriteMode")
        const warning=findChild(dialog.contentItem,"devBitWriteWarning")
        compare(mode.currentIndex,0)
        verify(!warning.visible)
        mode.currentIndex=1
        verify(warning.visible)
        cards.save()
        tryCompare(dialog,"visible",false)
        compare(cards.devices[1].bitWriteMode,"rmw")
        verify(Bindings.routeSignature(cards.devices[1])!==before)
        verify(!cards.devices[0].bitWriteMode)
        const row=Exchange.exportDevice(cards.devices[1],{})
        compare(row.BitWriteMode,"rmw")
        compare(Exchange.device(Exchange.fields(row),{}).bitWriteMode,"rmw")
        cards.edit(1)
        tryCompare(dialog,"opened",true)
        compare(mode.currentIndex,1)
        mode.currentIndex=0
        cards.save()
        tryCompare(dialog,"visible",false)
        verify(!cards.devices[1].bitWriteMode)
        compare(Bindings.routeSignature(cards.devices[1]),before)
    }
    function test_remote_change_invalidates_desktop_device_and_variable_drafts(){
        const win=createTemporaryObject(fieldWindow,test)
        const cards=findChild(win,"cards"),vars=findChild(win,"vars")
        cards.protocols=["modbus-tcp"]
        cards.devices=[Object.assign({},routes[0],{name:"回环",online:false})]
        cards.edit(0)
        cards.devices=[Object.assign({},cards.devices[0],{online:true,state:"online"})]
        verify(cards.checkDraft())
        cards.devices=[Object.assign({},cards.devices[0],{id:"another"})]
        verify(!cards.checkDraft())
        cards.devices=[Object.assign({},routes[0],{name:"回环"})]
        vars.workspace.loadConfig([record("speed","Int16","40001")])
        const editor=findChild(win,"variableEditor")
        const row=vars.variableRows[0]
        editor.showFor(row,true,0)
        verify(editor.routeUnchanged())
        vars.store.updateConfig("speed",{address:"40003"})
        editor.submitted(Object.assign({},row,{address:"40002"}))
        verify(editor.errorText.includes("已变更"))
        compare(vars.variableRows[0].address,"40003")
        cards.devices=[Object.assign({},cards.devices[0],{endpoint:"localhost:1503"})]
        verify(!editor.routeUnchanged())
    }
    function test_raw_frame_metadata_follows_received_format() {
        verify(session.beginRaw(points.lookup("raw")))
        const token=transport.calls[0].token
        transport.rawStateChanged("line",token,true,"")
        transport.rawFrame("line",token,"中","02 E4 B8 AD 03",3)
        const first=points.lookup("raw")
        compare(first.value,"中")
        compare(first.rawHex,false)
        compare(first.rawBytes,3)
        points.updateConfig("raw",{rxHex:true})
        compare(points.lookup("raw").rawHex,false)
        transport.rawFrame("line",token,"中","02 E4 B8 AD 03",3)
        compare(points.lookup("raw").rawHex,true)
        compare(points.lookup("raw").rawBytes,5)
        compare(points.lookup("raw").value,"02 E4 B8 AD 03")
        points.updateConfig("raw",{rxHex:false})
        transport.rawFrame("line",token,"","02 03",0)
        compare(points.lookup("raw").value,"")
        compare(points.lookup("raw").rawBytes,0)
        verify(points.lookup("raw").observedAt>0)
        session.endRaw()
        transport.rawStateChanged("line",token,false,"")
    }
    function test_device_request_and_raw_send_need_runtime_events() {
        const win=createTemporaryObject(fieldWindow,test)
        verify(!!win)
        const cards=findChild(win,"cards"), vars=findChild(win,"vars")
        compare(cards.onlineCount,0);compare(vars.rowCount,0)
        cards.devices=[Object.assign({},routes[0],{name:"现场设备",online:false,state:"offline"})]
        cards.changeConnection([0],true);compare(cards.requests,1);compare(cards.onlineCount,0)
        cards.changeConnection([0,1],true);compare(cards.requests,2);compare(cards.requestedIndices.join(","),"0,1")
        vars.workspace.loadConfig([Object.assign(record("raw","自由协议",""),{payload:"PING",rxEnd:"0A"})])
        vars.openRaw("raw")
        const terminal=findChild(win,"rawTerminal"), toggle=findChild(terminal,"rawToggle")
        tryCompare(terminal,"opened",true)
        verify(!toggle.enabled)
        cards.devices=[Object.assign({},cards.devices[0],{online:true,state:"online"})]
        tryCompare(toggle,"enabled",true);toggle.clicked()
        tryCompare(terminal,"pending",true);verify(!terminal.running)
        const token=transport.calls[0].token
        transport.rawStateChanged("line",token,true,"");tryCompare(terminal,"running",true)
        terminal.sendFrame();compare(transport.calls[1].type,"send");verify(terminal.sending)
        transport.rawSent("line",token,4,"")
        compare(terminal.lastFrame,"");compare(vars.variableRows[0].value,"")
        transport.rawFrame("line",token,"PONG","50 4F 4E 47",4)
        compare(terminal.lastFrame,"PONG");compare(vars.variableRows[0].value,"PONG")
        terminal.close();transport.rawStateChanged("line",token,false,"")
    }
}
