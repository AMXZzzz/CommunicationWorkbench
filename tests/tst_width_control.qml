import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

TestCase {
    name:"WidthControl"
    when:windowShown
    QtObject {
        id:store
        property string filePath:"width-test.json"
        function save(doc){return ""}
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
    }
    WorkbenchSession {id:session;runtime:testDisk.createFieldService();projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false}
    property var readings:({})
    property var errors:[]
    property var ids:["plc-1","plc-2","plc-3"]
    Connections {
        target:session.runtime
        function onVariableResult(id,token,operation,value,error){
            if(error)errors.push(error)
        }
    }
    Connections {
        target:session.variables.live
        function onReadingApplied(key,value,error,sampledAt,polling){
            if(!error)readings[key]=key.endsWith("-ready")?String(value):Number(value)
        }
    }
    function messages(){
        const text=[]
        for(let n=0;n<ui.outputModel.count;n++)text.push(ui.outputModel.get(n).body)
        return text.join("\n")
    }
    function trigger(name){
        const bridge=ui.engine.bridge
        const find=()=>bridge.actions.find(a=>a.title===name)
        tryVerify(()=>!!find() && bridge.enabled(find()))
        verify(bridge.trigger(find()))
    }
    function initTestCase(){
        const url=decodeURIComponent(Qt.resolvedUrl("../examples/WidthControl/WidthControl.json").toString())
        const data=JSON.parse(testDisk.read(url.replace(/^file:\/\/\/(?=[A-Za-z]:)/,"").replace(/^file:\/\//,"")))
        const endpoints=testDisk.widthEndpoints()
        compare(endpoints.length,3)
        data.devices.forEach((d,i)=>d.endpoint=endpoints[i])
        session.applyDocument(data)
        session.workspaceReady=true
        verify(ui.prepare())
        compare(ui.projects.map(p=>p.id),["WidthControl"])
        const generated=testDisk.read(ui.disk.root()+"/WidthControl/Workbench.g.cs")
        compare(generated.split("Variable<bool> @就绪").length,3)
        compare(generated.split("Variable<short> @就绪").length,2)
        for(const id of ids){
            const row=session.variables.rowFor(id+"-ready")
            compare(row.kind,id==="plc-2"?"Int16":"Bool")
            compare(row.address,id==="plc-2"?"400001":"100001")
            compare(row.access,"RO")
        }
        let offline=null
        compare(session.workflow.parameter("width-line","width","138",true,g=>{offline=g}),"")
        verify(offline?.details[0].includes("未运行"))
        compare(testDisk.generate(ui.disk.root(),"WidthControl"),"")
        ui.toggleProject(0)
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status("WidthControl")),45000)
        compare(ui.engine.status("WidthControl"),"运行中",messages())
        tryVerify(()=>ids.every(id=>readings[id+"-ready"]===(id==="plc-2"?"2":"ON") && readings[id+"-start"]===0),5000)
    }
    function test_01_notReady(){
        for(const [id,name] of [["plc-2","接驳台"],["plc-1","上板机"],["plc-3","下板机"]])
            checkBlocked(id,name)
    }
    function checkBlocked(id,name){
        trigger("切换"+name+"就绪")
        tryVerify(()=>readings[id+"-ready"]===(id==="plc-2"?"1":"OFF"))
        let result=null
        compare(session.workflow.parameter("width-line","width","138.5",false,g=>{result=g}),"")
        tryVerify(()=>result!==null)
        verify(result.details[0].includes(name+"未就绪"))
        for(const [i,id] of ids.entries()){
            compare(readings[id+"-target"],100+i*10)
            compare(readings[id+"-start"],0)
        }
        trigger("切换"+name+"就绪")
        tryVerify(()=>readings[id+"-ready"]===(id==="plc-2"?"2":"ON"))
    }
    function test_02_adjust(){
        let result=null
        compare(session.workflow.parameter("width-line","width","138.5",false,(group,items)=>{result={group,items}}),"")
        tryVerify(()=>ids.every(id=>readings[id+"-start"]===1),4000)
        verify(ids.every(id=>readings[id+"-target"]===138.5))
        tryVerify(()=>readings["plc-1-start"]===0 && readings["plc-3-start"]===1,4000)
        compare(readings["plc-1-actual"],138.5)
        tryVerify(()=>result!==null,7000)
        compare(result.group.success,3)
        compare(result.items.length,3)
        tryVerify(()=>ids.every(id=>readings[id+"-actual"]===138.5 && readings[id+"-start"]===0))
        verify(messages().includes("整线调宽完成"),messages())
        compare(errors,[])
        compare(session.hooks.active.size,0)
    }
    function test_03_sameTarget(){
        let result=null
        compare(session.workflow.parameter("width-line","width","138.5",true,g=>{result=g}),"")
        tryVerify(()=>result!==null,4000)
        compare(result.success,3)
        compare(errors,[])
    }
    function cleanupTestCase(){
        ui.engine.shutdown()
        tryVerify(()=>!ui.engine.workers.size)
        session.disconnectAll()
    }
}
