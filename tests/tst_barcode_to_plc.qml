import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

TestCase {
    name:"BarcodeToPlc"
    when:windowShown
    QtObject {
        id:store
        property string filePath:"barcode-test.json"
        function save(doc){return ""}
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
    }
    WorkbenchSession {id:session;runtime:testDisk.createFieldService();projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false}
    readonly property var bridge:ui.engine.bridge
    property var operations:[]
    property var frames:[]
    Connections {
        target:session.runtime
        function onRawFrame(id,token,text,hex){frames.push({text,hex})}
        function onVariableResult(id,token,operation,value,error){operations.push({id,operation,value,error})}
    }
    function messages(){
        const text=[]
        for(let i=0;i<ui.outputModel.count;i++)text.push(ui.outputModel.get(i).body)
        return text.join("\n")
    }
    function start(id="BarcodeToPlc"){
        if(!ui.engine.deployments[id])compare(testDisk.generate(ui.disk.root(),id),"")
        ui.toggleProject(ui.projects.findIndex(p=>p.id===id))
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status(id)),45000)
        if(ui.engine.status(id)!=="运行中")console.warn(messages())
        compare(ui.engine.status(id),"运行中")
    }
    function trigger(name){
        const find=()=>bridge.actions.find(a=>a.title===name)
        tryVerify(()=>!!find() && bridge.enabled(find()))
        verify(bridge.trigger(find()))
    }
    function initTestCase(){
        const url=decodeURIComponent(Qt.resolvedUrl("../examples/BarcodeToPlc/BarcodeToPlc.json").toString())
        const data=JSON.parse(testDisk.read(url.replace(/^file:\/\/\/(?=[A-Za-z]:)/,"").replace(/^file:\/\//,"")))
        const endpoints=testDisk.loopbackEndpoints()
        compare(endpoints.length,2)
        data.devices.forEach((d,i)=>d.endpoint=endpoints[i])
        session.applyDocument(data)
        session.workspaceReady=true
        compare(session.document().extensionExample,"BarcodeToPlc")
        verify(ui.prepare())
        const root=ui.disk.root()+"/BarcodeToPlc/"
        verify(testDisk.read(root+"BarcodeToPlc.sln").includes("BarcodeToPlc.csproj"))
        verify(testDisk.read(root+"Workbench.g.cs").includes("400101"))
        const source=root+"BarcodeToPlc/BarcodeToPlc.cs"
        const edited=testDisk.read(source)+"\n// user edit\n"
        verify(testDisk.write(source,edited))
        verify(ui.prepare())
        compare(testDisk.read(source),edited)
        start()
    }
    function test_01_frames(){
        trigger("模拟扫码")
        trigger("重发上次条码")
        trigger("模拟扫码")
        tryVerify(()=>operations.length>=6,8000)
        const expected=["PCB-000001","PCB-000001","PCB-000002"]
        compare(frames.map(f=>f.text),expected)
        verify(frames.every(f=>f.hex.replace(/ /g,"").endsWith("0D0A")))
        compare(operations.length,6)
        expected.forEach((code,i)=>{
            compare(operations[i*2],{id:"demo-plc",operation:"write",value:code,error:""})
            compare(operations[i*2+1],{id:"demo-plc",operation:"read",value:code,error:""})
        })
        tryVerify(()=>messages().includes("条码 PCB-000002 已写入测试 PLC 400101，回读一致"))
        compare(session.variables.rowFor("demo-barcode").lastReadValue,"PCB-000002")
    }
    function test_02_restart(){
        ui.engine.stop("BarcodeToPlc")
        tryVerify(()=>!ui.engine.workers.size && !session.devicesData.some(d=>d.online))
        compare(bridge.actions.length,0)
        start()
        trigger("模拟扫码")
        tryVerify(()=>operations.length===8)
        compare(operations[7].value,"PCB-000001")
    }
    function test_03_publish_subscribe(){
        ui.engine.stop("BarcodeToPlc")
        tryVerify(()=>!ui.engine.workers.size && !session.devicesData.some(d=>d.online))
        operations=[]
        frames=[]
        start("Traceability")
        start("Collector")
        const channel=session.variables.live.rawChannels.get("demo-scanner")
        compare(channel.client.owner.id,"Collector")
        trigger("模拟扫码")
        trigger("重发上次条码")
        trigger("模拟扫码")
        tryVerify(()=>operations.length>=6,8000)
        const codes=["PCB-000001","PCB-000001","PCB-000002"]
        compare(frames.map(f=>f.text),codes)
        compare(operations.length,6)
        codes.forEach((code,i)=>{
            compare(operations[i*2],{id:"demo-plc",operation:"write",value:code,error:""})
            compare(operations[i*2+1],{id:"demo-plc",operation:"read",value:code,error:""})
        })
        const key=session.variables.live.wireSignature(session.variables.rowFor("demo-barcode"))
        compare(session.journal.lastWrite(key).project,"Traceability")
        tryVerify(()=>messages().includes("已发布「扫码完成」 PCB-000002") && messages().includes("收到条码 PCB-000002"))
        const history=ui.engine.history
        const scans=kind=>history.snapshot("扫码完成","",kind,"").rows
        tryVerify(()=>scans("returned").length===3)
        const delivered=scans("returned")
        compare(delivered.map(r=>r.preview).reverse(),codes)
        verify(delivered[1].seq!==delivered[2].seq)
        for(const row of delivered){
            compare(row.publisher,"Collector")
            compare(row.receivers,["Traceability"])
            const d=history.detail(row.seq)
            compare(d.deliveries.length,1)
            compare(d.deliveries[0].method,"OnBarcode")
            compare(d.value,row.preview)
        }
        // A stopped subscriber misses this scan. Restarting must not replay it or duplicate writes.
        ui.engine.stop("Traceability")
        tryVerify(()=>!ui.engine.workers.has("Traceability"))
        trigger("模拟扫码")
        tryVerify(()=>messages().includes("已发布「扫码完成」 PCB-000003"))
        tryVerify(()=>scans("none").length===1)
        compare(scans("none")[0].preview,"PCB-000003")
        start("Traceability")
        trigger("模拟扫码")
        tryVerify(()=>messages().includes("条码 PCB-000004 已写入测试 PLC 400101，回读一致"))
        compare(operations.length,8)
        compare(operations[6].value,"PCB-000004")
        compare(operations[7].value,"PCB-000004")
        tryVerify(()=>scans("returned").length===4)
        compare(scans("").length,5)
        ui.engine.stop("Collector")
        tryVerify(()=>!session.variables.live.rawChannels.size && !bridge.actions.length)
    }
    function cleanupTestCase(){
        ui.engine.shutdown()
        tryVerify(()=>!ui.engine.workers.size)
        session.disconnectAll()
    }
}
