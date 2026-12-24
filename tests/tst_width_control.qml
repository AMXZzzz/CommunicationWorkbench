import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"
import "../qml/Workbench/Domain/MesObservations.js" as Observations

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
    property var writes:[]
    property var errors:[]
    property var ids:["plc-1","plc-2","plc-3"]
    Connections {
        target:session.runtime
        function onVariableResult(id,token,operation,value,error){
            if(error)errors.push(error)
            else if(operation==="write")writes.push({id,value})
        }
    }
    Connections {
        target:session.variables.live
        function onReadingApplied(key,value,error,sampledAt,polling){
            if(!error)readings[key]=key.endsWith("-ready")||key.endsWith("-start")?String(value):Number(value)
        }
    }
    function startValue(id,active){
        return id==="plc-3"?(active?"1":"0"):(active?"ON":"OFF")
    }
    function hasStart(id,active){
        const line=session.lineRecords[0],station=line.stations.find(s=>s.deviceId===id)
        return readings[id+"-start"]===startValue(id,active)
            && Observations.stationState(session.workflow.catalog,line,station,Date.now())===(active?"run":"stop")
    }
    function checkWrites(){
        for(const id of ids)
            compare(writes.filter(w=>w.id===id).map(w=>w.value),["138.5",startValue(id,true),startValue(id,false)],id)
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
        const sourceDir=ui.disk.root()+"/WidthControl/WidthControl/"
        for(const file of ["WidthControl.cs","Axis.cs","LoopbackPlc.cs"])
            verify(testDisk.read(sourceDir+file).length>0,"调宽示例缺少 "+file)
        const generated=testDisk.read(ui.disk.root()+"/WidthControl/Workbench.g.cs")
        compare(generated.split("Variable<bool> @就绪").length,3)
        compare(generated.split("Variable<short> @就绪").length,2)
        compare(generated.split("Variable<bool> @开始调宽").length,3)
        compare(generated.split("Variable<short> @开始调宽").length,2)
        for(const id of ids){
            const row=session.variables.rowFor(id+"-ready")
            compare(row.kind,id==="plc-2"?"Int16":"Bool")
            compare(row.address,id==="plc-2"?"400001":"100001")
            compare(row.access,"RO")
            const start=session.variables.rowFor(id+"-start")
            compare(start.kind,id==="plc-3"?"Int16":"Bool")
            compare(start.address,id==="plc-3"?"400004":"000001")
            compare(start.access,"RW")
        }
        let offline=null
        compare(session.workflow.parameter("width-line","width","138",true,g=>{offline=g}),"")
        verify(offline?.details[0].includes("未运行"))
        compare(testDisk.generate(ui.disk.root(),"WidthControl"),"")
        ui.toggleProject(0)
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status("WidthControl")),45000)
        compare(ui.engine.status("WidthControl"),"运行中",messages())
        tryVerify(()=>ids.every(id=>readings[id+"-ready"]===(id==="plc-2"?"2":"ON") && hasStart(id,false)),5000)
    }
    function test_01_notReady(){
        for(const [id,name] of [["plc-2","接驳台"],["plc-1","上板机"],["plc-3","下板机"]])
            checkBlocked(id,name)
    }
    function test_01_twoNotReady(){
        trigger("切换上板机就绪")
        trigger("切换接驳台就绪")
        tryVerify(()=>readings["plc-1-ready"]==="OFF" && readings["plc-2-ready"]==="1")
        let result=null
        compare(session.workflow.parameter("width-line","width","138.5",false,g=>{result=g}),"")
        tryVerify(()=>result!==null)
        verify(result.details[0].includes("上板机、接驳台未就绪"))
        compare(writes,[])
        trigger("切换上板机就绪")
        trigger("切换接驳台就绪")
        tryVerify(()=>readings["plc-1-ready"]==="ON" && readings["plc-2-ready"]==="2")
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
            verify(hasStart(id,false))
        }
        compare(writes,[])
        trigger("切换"+name+"就绪")
        tryVerify(()=>readings[id+"-ready"]===(id==="plc-2"?"2":"ON"))
    }
    function test_02_adjust(){
        let result=null
        compare(session.workflow.parameter("width-line","width","138.5",false,(group,items)=>{result={group,items}}),"")
        tryVerify(()=>ids.every(id=>hasStart(id,true)),4000)
        verify(ids.every(id=>readings[id+"-target"]===138.5))
        tryVerify(()=>hasStart("plc-1",false) && hasStart("plc-3",true),4000)
        compare(readings["plc-1-actual"],138.5)
        tryVerify(()=>result!==null,7000)
        compare(result.group.success,3)
        compare(result.items.length,3)
        tryVerify(()=>ids.every(id=>readings[id+"-actual"]===138.5 && hasStart(id,false)))
        checkWrites()
        verify(messages().includes("整线调宽完成"),messages())
        compare(errors,[])
        compare(session.hooks.active.size,0)
    }
    function test_03_sameTarget(){
        writes=[]
        let result=null
        compare(session.workflow.parameter("width-line","width","138.5",true,g=>{result=g}),"")
        tryVerify(()=>result!==null,4000)
        compare(result.success,3)
        checkWrites()
        tryVerify(()=>ids.every(id=>hasStart(id,false)))
        compare(errors,[])
    }
    function test_04_rejectReadyCodeAsStart(){
        // 2 是接驳台的就绪码，不能用作任何工站的启动值。
        writes=[]
        verify(!session.variables.requestCommand("plc-2-start","2",0))
        let failure=null
        verify(session.variables.requestCommand("plc-3-start","2",0,e=>{failure=e}))
        tryVerify(()=>failure!==null)
        verify(failure.includes("Modbus 异常码 03"),failure)
        compare(errors,[failure])
        compare(writes,[])
        delete readings["plc-3-start"]
        tryVerify(()=>ids.every(id=>hasStart(id,false)))
    }
    function restartWithTypes(change){
        ui.engine.stop("WidthControl")
        tryVerify(()=>!ui.engine.workers.size && !session.devicesData.some(d=>d.online))
        const data=session.document()
        change(data)
        readings={}
        writes=[]
        errors=[]
        session.applyDocument(data)
        verify(ui.prepare())
        compare(testDisk.generate(ui.disk.root(),"WidthControl"),"")
        ui.toggleProject(0)
    }
    function test_05_mixedWidths(){
        // 上板机保留一位小数，接驳台用整数，下板机用无符号目标和有符号反馈。
        restartWithTypes(data=>{
            data.lines[0].params[0].precision=0
            for(const row of data.variables){
                if(row.deviceId!=="plc-1" && (row.key.endsWith("-target") || row.key.endsWith("-actual")))
                    row.decimals=0
                if(row.key==="plc-3-target")row.kind="UInt16"
            }
        })
        tryVerify(()=>ui.engine.status("WidthControl")==="运行中",15000)
        const generated=testDisk.read(ui.disk.root()+"/WidthControl/Workbench.g.cs")
        for(const type of ["decimal","short","ushort"])
            verify(generated.includes("Variable<"+type+"> @目标宽度"),type)
        tryVerify(()=>ids.every(id=>hasStart(id,false)))
        let result=null
        compare(session.workflow.parameter("width-line","width","138",false,g=>{result=g}),"")
        tryVerify(()=>result!==null,8000)
        compare(result.success,3)
        tryVerify(()=>ids.every(id=>readings[id+"-actual"]===138 && hasStart(id,false)))
        compare(errors,[])
    }
    function test_06_invalidWidth(){
        restartWithTypes(data=>{
            const row=data.variables.find(v=>v.key==="plc-2-actual")
            row.kind="Bool"
            row.address="100002"
            row.decimals=0
        })
        tryVerify(()=>messages().includes("接驳台的「当前宽度」须为数值类型"),15000)
        verify(!session.devicesData.some(d=>d.online))
        compare(writes,[])
    }
    function cleanupTestCase(){
        ui.engine.shutdown()
        tryVerify(()=>!ui.engine.workers.size)
        session.disconnectAll()
    }
}
