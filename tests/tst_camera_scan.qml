import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"
import "../qml/Workbench/Domain/MesObservations.js" as Observations

// Use the shipped project and a real extension host. Both TCP peers run on
// loopback. Observe the raw frames and Modbus traffic, not only the console.
TestCase {
    name:"CameraScan"
    when:windowShown
    QtObject {
        id:store
        property string filePath:"camera-scan-test.json"
        function save(doc){return ""}
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
    }
    WorkbenchSession {id:session;runtime:testDisk.createFieldService();projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false}
    readonly property var bridge:ui.engine.bridge
    property var sent:[]
    property var frames:[]
    property var writes:[]
    property var errors:[]
    property var readings:({})
    property var readbacks:[]

    Connections {
        target:session.runtime
        function onRawSent(id,token,count,error){
            if(error)errors.push(error)
            sent.push({id,count})
        }
        function onRawFrame(id,token,text,hex){
            if(id!=="cam-demo" || !hex.replace(/ /g,"").endsWith("0D0A"))errors.push(hex)
            frames.push(text)
        }
        function onVariableResult(id,token,operation,value,error){
            if(error)errors.push(error)
            if(operation==="write")writes.push({id,value})
        }
    }
    Connections {
        target:session.variables.live
        function onReadingApplied(key,value,error,sampledAt,polling){
            if(error)errors.push(error)
            readings[key]=value
            if(key==="scan-code" && !polling)readbacks.push(value)
        }
    }
    function messages(){
        const lines=[]
        for(let i=0;i<ui.outputModel.count;++i)lines.push(ui.outputModel.get(i).body)
        return lines.join("\n")
    }
    function trigger(title){
        const find=()=>bridge.actions.find(a=>a.title===title)
        tryVerify(()=>!!find() && bridge.enabled(find()),5000,title)
        verify(bridge.trigger(find()),title)
    }
    function start(){
        const index=ui.projects.findIndex(p=>p.id==="CameraScan")
        verify(index>=0)
        ui.toggleProject(index)
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status("CameraScan")),45000)
        compare(ui.engine.status("CameraScan"),"运行中",messages())
        tryVerify(()=>session.devicesData.every(d=>d.online))
        compare(session.variables.live.rawChannels.get("cam-demo")?.client?.owner.id,"CameraScan")
    }
    function initTestCase(){
        const url=decodeURIComponent(Qt.resolvedUrl("../examples/CameraScan/CameraScan.json").toString())
        const data=JSON.parse(testDisk.read(url.replace(/^file:\/\/\/(?=[A-Za-z]:)/,"").replace(/^file:\/\//,"")))
        const endpoints=testDisk.loopbackEndpoints()
        compare(endpoints.length,2)
        compare(data.devices.length,2)
        data.devices.forEach((d,i)=>{
            verify(!d.autoConnect && /^127\.0\.0\.1:\d+$/.test(endpoints[i]))
            d.endpoint=endpoints[i]
        })
        session.applyDocument(data)
        session.workspaceReady=true
        compare(session.document().extensionExample,"CameraScan")
        const line=session.lineRecords[0]
        compare(line.id,"scan-line")
        compare(line.stations.map(s=>s.deviceId),["plc-demo"])
        compare(line.solos.map(s=>s.deviceId),["cam-demo"])
        compare(line.kpis.map(k=>k.variableKey),["scan-request","scan-code","scan-status","scan-ack"])
        compare(session.devicesData.filter(d=>d.id==="cam-demo" && d.protocol==="raw-tcp").length,1)
        verify(Observations.soloStale(session.workflow.catalog,line.solos[0],Date.now()))
        verify(ui.prepare(),messages())
        compare(ui.projects.filter(p=>p.id==="CameraScan").length,1)
        const dir=ui.disk.root()+"/CameraScan/CameraScan/"
        for(const source of ["CameraScan.cs","DemoDevices.cs"])verify(testDisk.read(dir+source).length>0,source)
        compare(testDisk.generate(ui.disk.root(),"CameraScan"),"")
        start()
    }
    function cycle(id,title,status,code,expectedFrames,summary){
        const frameStart=frames.length, writeStart=writes.length, readStart=readbacks.length
        const sendStart=sent.length, journal=session.journal.records, before=journal.count
        trigger(title)
        tryVerify(()=>frames.length>frameStart,5000,title)
        compare(frames[frameStart],"ACK,"+id)
        compare(readings["scan-request"],String(id))
        if(status===3){
            // An ACK alone is not a scan. A second PLC request while waiting
            // must not be queued or trigger another exposure.
            trigger("PLC 请求扫码")
            tryVerify(()=>messages().includes("扫码忙"))
        }
        tryVerify(()=>messages().includes("请求 #"+id+" 已收尾 · "+summary),10000,title)
        const bindings=messages().split("\n").filter(line=>line.includes("模拟 PLC 绑定 #"+id+" · "))
        compare(bindings.length,code?1:0)
        if(code)verify(bindings[0].includes("模拟 PLC 绑定 #"+id+" · "+code))
        compare(sent.slice(sendStart),[{id:"cam-demo",count:("TRIGGER,"+id+"\r\n").length}])
        compare(frames.slice(frameStart),["ACK,"+id].concat(expectedFrames))
        // Both clients see the raw frame exactly as received, including ACK-only timeouts.
        const raw=session.variables.rowFor("scan-channel")
        compare(raw.value,frames[frames.length-1])
        compare(raw.rawHex,false)
        compare(raw.rawBytes,raw.value.length) // This sample sends ASCII plus a CRLF delimiter.
        verify(raw.observedAt>0)
        session.variables.store.tableModel.flushNow()
        const reading=session.remoteRequest("state",{owner:"test"}).readings.find(r=>r.key===raw.key)
        compare(reading.value,raw.value)
        compare(reading.observedAt,raw.observedAt)
        compare(reading.rawBytes,raw.rawBytes)
        compare(reading.rawHex,false)
        compare(reading.stale,false)
        compare(readings["scan-ack"],String(id))
        compare(readbacks.slice(readStart),code?[code]:[])
        const points=[]
        for(let i=journal.count-before-1;i>=0;--i){
            const row=journal.get(i)
            if(row.kind==="写入" && row.project==="CameraScan")points.push(row.point)
        }
        const payload=code?[code]:[]
        compare(points,(code?["scan-code"]:[]).concat(["scan-status","scan-result"]))
        compare(writes.slice(writeStart),payload.concat([String(status),String(id)]).map(value=>({id:"plc-demo",value})))
        compare(errors,[])
    }
    function test_requestToBinding(){
        verify(!Observations.soloStale(session.workflow.catalog,session.lineRecords[0].solos[0],Date.now()))
        cycle(1,"PLC 请求扫码",1,"PCB-000001",["CODE,1,PCB-000001"],"已绑定 PCB-000001")
        cycle(2,"重复上次条码",1,"PCB-000001",["CODE,2,PCB-000001"],"已绑定 PCB-000001")
        cycle(3,"模拟未读码",2,"",["NOREAD,3"],"未读码")
        cycle(4,"模拟响应超时",3,"",[],"相机超时")
        // A valid-looking response to #4 arrives during #5 on the same socket.
        // Only the new response may reach the PLC string register.
        cycle(5,"PLC 请求扫码",1,"PCB-000002",["CODE,4,LATE-000000","CODE,5,PCB-000002"],"已绑定 PCB-000002")
        compare(session.variables.rowFor("scan-code").lastReadValue,"PCB-000002")
        ui.engine.stop("CameraScan")
        tryVerify(()=>!ui.engine.workers.size && !session.variables.live.rawChannels.size)
        tryVerify(()=>!session.devicesData.some(d=>d.online))
        compare(bridge.actions.length,0)
    }
    function cleanupTestCase(){
        ui.engine.shutdown()
        tryVerify(()=>!ui.engine.workers.size)
        session.disconnectAll()
    }
}
