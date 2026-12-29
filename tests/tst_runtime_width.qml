import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

// Actual Workbench.Host, SDK, hook scheduler and field workflow. No network adapter is used.
TestCase {
    name:"RuntimeWidth"
    when:windowShown
    readonly property string templateId:"yxd-mes-width"
    readonly property string project:"WidthControl"
    property string firstVersion:""
    property string firstSource:""
    property string dir:""
    property var writes:[]
    property var reads:[]
    property var states:({})
    property var slots:["config","ready","alarm","target","current","status","confirm","done"]
    property var receipts:({})
    property string failAt:""
    property int serial:0

    QtObject {
        id:store
        property string filePath:"runtime-width.json"
        function save(doc){return ""}
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
    }
    QtObject {
        id:wire
        signal deviceStateChanged(string id,string state,string message)
        signal variableResult(string id,string token,string operation,string value,string error)
        signal rawStateChanged(string id,string token,bool active,string error)
        signal rawFrame(string id,string token,string text,string hex)
        signal rawSent(string id,string token,int count,string error)
        function readVariable(id,token,row){
            const slot=JSON.parse(row.slotId)[1]
            reads.push(id)
            variableResult(id,token,"read",String(states[id][slot]),"")
        }
        function writeVariable(id,token,row,value){
            const slot=JSON.parse(row.slotId)[1], state=states[id]
            const failure=failAt===id+"."+slot && Number(value)!==0
            writes.push(id+"."+slot+"="+Number(value))
            if(!failure){
                state[slot]=Number(value)
                if(slot==="target")state.status=state.target===state.current?0:1
                else if(slot==="confirm"){state.status=Number(value)?2:0;state.done=0}
            }
            variableResult(id,token,"write","",failure?"模拟写入失败":"")
        }
        function disconnectDevice(id){}
        function connectDevice(id,config){}
    }
    WorkbenchSession {id:session;runtime:wire;projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false}
    readonly property var flow:session.workflow
    function messages(){
        const text=[]
        for(let n=0;n<ui.outputModel.count;n++)text.push(ui.outputModel.get(n).body)
        return text.join("\n")
    }
    function device(id,n){
        states[id]={config:2,ready:256,alarm:0,target:150,current:150,status:0,confirm:0,done:0}
        return {id,name:"设备"+id,protocol:"modbus-tcp",endpoint:"127.0.0.1:"+(22000+n),autoConnect:false,station:"1",order:"CDAB"}
    }
    function points(id,offset){
        return slots.map((s,i)=>{
            const width=["target","current"].includes(s), wide=width || s==="status"
            return {deviceId:id,key:"var-"+(++serial),name:"名称"+i,address:String(400101+offset+3*i),
                kind:wide?"Int32":"UInt16",byteLength:wide?4:2,decimals:width?1:0,period:200,poll:false,
                access:["target","confirm"].includes(s)?"RW":"RO",templateId,slotId:JSON.stringify([templateId,s])}
        })
    }
    function key(id,slot){
        return session.variables.store.rows.find(r=>r.deviceId===id && r.slotId===JSON.stringify([templateId,slot])).key
    }
    function line(id,devices){
        const param="width"
        return {id,name:"产线"+id,masterDeviceId:"",params:[{id:param,name:"板宽",precision:1,unit:"mm",variableKey:""}],
            stations:devices.map((deviceId,n)=>({id:id+"-"+n,name:deviceId,deviceId,bindings:{},
                paramBindings:deviceId==="U"?{}:{[param]:key(deviceId,"target")}})),solos:[],rules:[],kpis:[]}
    }
    function online(){
        session.devicesData=session.devicesData.map(d=>Object.assign({},d,{online:true,state:"online"}))
    }
    function start(id,width){
        const request=++serial
        compare(flow.parameter(id,"width",String(width),true,g=>{receipts[request]=g}),"")
        return request
    }
    function result(r,ok){
        tryVerify(()=>!!receipts[r],8000)
        compare(!receipts[r].postError && receipts[r].success===receipts[r].total,ok,JSON.stringify(receipts[r])+"\n"+messages())
    }
    function complete(id){
        const s=states[id];s.current=s.target;s.status=3;s.done=1
        tryVerify(()=>s.confirm===0,5000)
    }
    function idle(){tryVerify(()=>!session.transitionProblem() && !flow.parameterTasks.length,5000)}
    function running(){
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status(project)),45000)
        compare(ui.engine.status(project),"运行中",messages())
        verify(ui.engine.workers.get(project).runtimeCatalog)
        if(firstVersion){
            compare(ui.engine.deployments[project].version,firstVersion)
            compare(testDisk.read(dir+"Workbench.g.cs"),firstSource)
        }
    }
    function initTestCase(){
        session.applyDocument({devices:[device("A",1),device("B",2),device("U",3)],
            variables:points("A",0).concat(points("B",100),points("U",200)),lines:[],templates:[]})
        online()
        session.workspaceReady=true
        compare(session.saveLineRecords([line("L",["A","U"]),line("R",["B"]),line("S",["A"])]),"")
        const sources=["WidthControl.cs","Axis.cs"].map(path=>{
            const url=decodeURIComponent(Qt.resolvedUrl("../examples/YxdWidthControl/"+path).toString())
            return {path,source:testDisk.read(url.replace(/^file:\/\/\/(?=[A-Za-z]:)/,"").replace(/^file:\/\//,""))}
        })
        compare(ui.disk.initializeSources([project],[sources]),"")
        dir=ui.disk.root()+"/WidthControl/"
        const csproj=dir+"WidthControl/WidthControl.csproj"
        verify(testDisk.write(csproj,testDisk.read(csproj).replace("</PropertyGroup>",
            "<WorkbenchRuntimeCatalog>true</WorkbenchRuntimeCatalog></PropertyGroup>")))
        verify(ui.prepare(),messages())
        firstSource=testDisk.read(dir+"Workbench.g.cs")
        verify(firstSource.includes("Workbench.SDK.RuntimeCatalog"))
        verify(!firstSource.includes("设备A"))
        compare(testDisk.generate(ui.disk.root(),project),"")
        ui.toggleProject(0)
        running()
        firstVersion=ui.engine.deployments[project].version
        compare(session.hooks.guards.length,4)
    }
    function init(){writes=[];reads=[];failAt=""}
    function test_01_independent(){
        const left=start("L",160), right=start("R",180)
        result(left,true);result(right,true)
        tryVerify(()=>states.A.confirm===1 && states.B.confirm===1)
        verify(!reads.includes("U"))
        compare(flow.snapshot().parameterTasks.length,2)
        verify(flow.parameterBusy("L","width"))
        verify(session.saveLineRecords([]).length>0)
        compare(session.lineRecords.length,3)
        result(start("L",165),false)
        result(start("S",172),false)
        complete("B")
        tryVerify(()=>!flow.parameterBusy("R","width"))
        verify(flow.parameterBusy("L","width"))
        result(start("R",188),true)
        tryVerify(()=>states.B.confirm===1)
        complete("A");complete("B");idle()
        compare(writes.filter(x=>x.startsWith("A.")),["A.target=160","A.confirm=1","A.confirm=0"])
        compare(writes.filter(x=>x.startsWith("B.")),["B.target=180","B.confirm=1","B.confirm=0","B.target=188","B.confirm=1","B.confirm=0"])
        verify(!writes.some(x=>x.startsWith("U.")))
    }
    function test_02_addWithoutBuild(){
        const prior=ui.engine.workers.get(project)
        compare(session.updateDevices(session.devicesData.concat([device("C",4)])),"")
        online()
        const pointsC=points("C",300)
        const edits=pointsC.map(p=>Object.assign({id:p.slotId,existing:false},p))
        compare(session.variables.store.applyTemplateRows(3,{id:templateId,name:"测试模板"},edits,[]).added,8)
        verify(key("C","target").startsWith("var-"))
        compare(session.saveLineRecords([line("L",["A","C","U"]),line("R",["B"])]),"")
        tryVerify(()=>ui.engine.workers.get(project)!==prior)
        running()
        states.C.ready=0
        result(start("L",166),false)
        verify(writes.length===0)
        states.C.ready=256
        result(start("L",166),true)
        tryVerify(()=>states.A.confirm===1 && states.C.confirm===1)
        complete("C");complete("A");idle()
        verify(!reads.includes("B") && !reads.includes("U"))
    }
    function test_03_partialAndGuards(){
        failAt="C.target"
        result(start("L",175),false)
        idle()
        verify(!writes.some(x=>x.includes(".confirm=")))
        writes=[]
        for(const s of ["target","confirm"]){
            let error
            verify(session.variables.requestCommand(key("C",s),"1",0,err=>{error=err},{name:"仿造 (WidthControl)"}))
            tryVerify(()=>error!==undefined)
            verify(!!error)
        }
        compare(writes,[])
    }
    function test_03a_failedHandshake(){
        failAt="C.confirm"
        const r=start("L",181)
        result(r,false)
        idle()
        compare(receipts[r].success,2)
        verify(flow.lastOutcome.postError.includes("写入已确认"))
        verify(!flow.lastOutcome.checking)
        for(const id of ["A","C"]){
            compare(writes.filter(x=>x.startsWith(id+".")),[id+".target=181",id+".confirm=1",id+".confirm=0"])
            compare(states[id].confirm,0)
        }
    }
    function test_03b_badBindings(){
        const bad=line("L",["A","C"])
        bad.stations[1].paramBindings.width=key("C","confirm")
        compare(session.saveLineRecords([bad,line("R",["B"])]),"")
        running()
        result(start("L",182),false)
        compare(writes,[])
        compare(session.updateDevices(session.devicesData.concat([device("D",5)])),"")
        online()
        const edits=points("D",400).slice(0,-1).map(p=>Object.assign({id:p.slotId,existing:false},p))
        compare(session.variables.store.applyTemplateRows(4,{id:templateId,name:"测试模板"},edits,[]).added,7)
        compare(session.saveLineRecords([line("L",["A","D"]),line("R",["B"])]),"")
        running()
        const request=start("L",183)
        result(request,false)
        verify(receipts[request].details.join("").includes("缺少模板点位"),JSON.stringify(receipts[request]))
        compare(writes,[])
        compare(session.saveLineRecords([line("L",["A","C"]),line("R",["B"])]),"")
        compare(session.deleteDevice(4),"")
        running()
    }
    function test_04_removeWithoutBuild(){
        compare(session.saveLineRecords([line("L",["A","U"]),line("R",["B"])]),"")
        compare(session.deleteDevice(3),"")
        running()
        result(start("L",states.A.current),true)
        idle()
        verify(!reads.includes("C"))
        compare(writes,["A.target="+states.A.current])
    }
    function test_05_stoppedGuard(){
        ui.engine.stop(project)
        tryVerify(()=>!ui.engine.workers.size)
        const r=start("R",202)
        result(r,false)
        verify(receipts[r].details.join("").includes("未运行"))
        compare(writes,[])
    }
    function cleanupTestCase(){ui.engine.shutdown();tryVerify(()=>!ui.engine.workers.size)}
}
