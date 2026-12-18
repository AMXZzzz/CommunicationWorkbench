import QtQuick
import QtQuick.Controls
import QtTest
import Workbench.Shell
import Workbench.Theme
import "../qml/Workbench/Studio"

TestCase {
    name:"ExtensionEngine"
    when:windowShown
    QtObject {
        id:wire
        property int writes:0
        property string last:""
        property var supportedProtocols:["raw-tcp","modbus-tcp"]
        signal deviceStateChanged(string id,string state,string message)
        signal variableResult(string id,string token,string operation,string value,string error)
        signal rawStateChanged(string id,string token,bool active,string error)
        signal rawFrame(string id,string token,string text,string hex)
        signal rawSent(string id,string token,int count,string error)
        function readVariable(id,token,row){variableResult(id,token,"read",row.key==="v3"?"12.7":"42","")}
        function writeVariable(id,token,row,value){last=id+"/"+row.address+"="+value;++writes;variableResult(id,token,"write","","")}
        function startRaw(id,token,row){rawStateChanged(id,token,true,"")}
        function sendRaw(id,token,value,hex){rawFrame(id,token,value,"");rawSent(id,token,value.length,"")}
        function stopRaw(id,token){rawStateChanged(id,token,false,"")}
    }
    QtObject {
        id:store
        property string filePath:"local-test.json"
        function loadAlarmHistory(){return []}
        function save(doc){return ""}
    }
    WorkbenchSession {id:session;runtime:wire;projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false;visible:true;width:1200;height:720}
    ApplicationWindow {
        id:field
        width:1100;height:760
        WorkbenchTheme {id:colors;themeId:"dark"}
        WorkbenchTitleBar {
            theme:colors;pageName:"设备管理";width:parent.width;captionButtonsWidth:0
            taskCount:center.active;taskErrors:center.errors;onOpenTasks:center.open()
        }
        TaskCenter {id:center;theme:colors;studio:ui;journal:session.journal}
    }
    function seen(text) {
        const model=ui.outputModel
        for(let n=0;n<model.count;n++) if(model.get(n).body.includes(text))return true
        return false
    }
    function phase(id,value) {
        tryVerify(()=>ui.engine.status(id)===value || ui.engine.status(id)==="失败",45000)
        if(ui.engine.status(id)!==value) {
            for(let n=0;n<ui.outputModel.count;n++)console.log(ui.outputModel.get(n).body)
        }
        compare(ui.engine.status(id),value)
    }
    function initTestCase(){
        session.applyDocument({devices:[{id:"one",name:"一号线",protocol:"modbus-tcp",endpoint:"localhost:2502"},
            {id:"two",name:"二号线",protocol:"modbus-tcp",endpoint:"localhost:2503"}],
            variables:[{deviceId:"one",name:"速度",key:"v1",address:"40001",kind:"Int16",access:"RO"},
                       {deviceId:"two",name:"目标",key:"v2",address:"40002",kind:"Int16",access:"RW"},
                       {deviceId:"one",name:"温度",key:"v3",address:"40003",kind:"Int16",decimals:1,access:"RO"}],lines:[],templates:[]})
        session.devicesData=session.devicesData.map(d=>Object.assign({},d,{online:true}))
        ui.requestActivate()
        wait(100)
    }
    function source(text) {
        verify(testDisk.write(ui.disk.root()+"/Collector/Collector/Collector.cs",text))
    }
    function toggle(i){ui.toggleProject(i)}
    function test_01_workspace(){
        verify(ui.prepare())
        verify(testDisk.read(ui.disk.root()+"/Collector/Workbench.g.cs").includes("Variable<decimal> @温度"))
    }
    function test_02_parallel(){
        compare(ui.engine.status("Collector"),"未编译")
        toggle(0)
        toggle(1)
        phase("Traceability","运行中")
        phase("Collector","运行中")
        const before=ui.engine.workers.get("Collector")
        const base=ui.engine.deployments.Collector.version
        const approved=ui.engine.hashFor(0)
        ui.updateInfo(0,Object.assign({},ui.info(0),{purpose:"只改工程说明",approved}))
        ui.engine.restart(0)
        tryVerify(()=>ui.engine.workers.get("Collector")!==before,45000)
        phase("Collector","运行中")
        verify(seen("源码未变，复用版本 "+base.slice(0,12)))
        compare(ui.info(0).approved,approved)
        const running=ui.engine.workers.get("Collector")
        source("class Broken { public }")
        ui.engine.restart(0)
        tryVerify(()=>!ui.engine.builds.size,45000)
        verify(ui.engine.workers.get("Collector")===running)
        compare(ui.engine.deployments.Collector.version,base)
        compare(ui.engine.plans.Collector,running.hash)
        compare(ui.info(0).approved,approved)
        verify(seen("原版本继续运行"))
        source('using Workbench.SDK; class Updated: Extension {public override void OnStart(){Log.Info("updated-ok");}}')
        ui.engine.compile(0)
        tryVerify(()=>!ui.engine.builds.size,45000)
        verify(ui.engine.workers.get("Collector")===running)
        compare(ui.engine.deployments.Collector.version,base)
        ui.engine.restart(0)
        tryVerify(()=>ui.engine.workers.get("Collector")!==running,45000)
        phase("Collector","运行中")
        verify(seen("updated-ok"))
        verify(ui.engine.deployments.Collector.version!==base)
        compare(ui.info(0).approved,"")
        toggle(0)
        phase("Collector","已停止")
        compare(ui.engine.status("Traceability"),"运行中")
        toggle(2)
        phase("MesReporter","运行中")
        toggle(2)
        phase("MesReporter","已停止")
        const lastGood=ui.engine.deployments.Collector.version
        source("class Broken { public }")
        toggle(0)
        phase("Collector","失败")
        verify(seen("CS"))
        compare(ui.engine.deployments.Collector.version,lastGood)
        compare(ui.engine.status("Traceability"),"运行中")
        source("using Workbench.SDK; class Fault : Extension {public override void OnStart(){Environment.Exit(7);} }")
        toggle(0)
        phase("Collector","失败")
        verify(seen("退出码 7"))
        compare(ui.engine.status("Traceability"),"运行中")
        source([
            "using Workbench.SDK; namespace Workshop; public class Collector: Extension {",
            "public override async Task OnStartAsync(){",
            "Devices.一号线.速度.ValueChanged += n => Log.Info(\"callback=\"+n);",
            "short n=await Devices.一号线.速度.ReadAsync();",
            "decimal temp=await Devices.一号线.温度.ReadAsync(); Log.Info(\"temp=\"+temp.ToString(System.Globalization.CultureInfo.InvariantCulture));",
            "await Devices.二号线.目标.WriteAsync((short)(n+1));",
            "try { await Devices.一号线.速度.WriteAsync((short)9); } catch(InvalidOperationException){ Log.Info(\"denied\"); }",
            "Events.Publish(\"扫码完成\",\"ABC123\"); }",
            "public override void OnStop(){Log.Info(\"stopped-hook\");} }"].join("\n"))
        toggle(0)
        phase("Collector","运行中")
        tryVerify(()=>seen("收到条码 ABC123"),3000)
        verify(seen("denied"))
        verify(seen("callback=42"))
        verify(seen("temp=12.7"))
        compare(wire.last,"two/40002=43")
        compare(wire.writes,1)
        const live=session.variables.live
        const key=live.wireSignature(session.variables.rowFor("v2"))
        compare(session.journal.lastWrite(key).project,"Collector")
        compare(session.journal.lastWrite(key).input,"43")
        verify(!session.journal.lastWrite(live.wireSignature(session.variables.rowFor("v1"))))
        toggle(0)
        phase("Collector","已停止")
        verify(seen("stopped-hook"))
        toggle(1)
        phase("Traceability","已停止")
    }
    function test_03_stop_timeout(){
        source("using Workbench.SDK; class Slow : Extension { public override void OnStop(){Thread.Sleep(Timeout.Infinite);} }")
        toggle(0)
        phase("Collector","运行中")
        toggle(0)
        phase("Collector","失败")
        verify(seen("停止超时"))
        compare(ui.engine.workers.size,0)
    }
    function test_04_config(){
        session.workspaceReady=true
        source("using Workbench.SDK; class Setup: Extension {public override async Task OnStartAsync(){var d=await Devices.AddAsync(new DeviceConfig(\"扫码枪\",\"raw-tcp\",\"127.0.0.1:9000\")); Log.Info(d.Name+\"-added\");} }")
        toggle(0)
        phase("Collector","运行中")
        verify(seen("扫码枪-added"))
        compare(session.devicesData.length,3)
        compare(session.devicesData[2].autoConnect,false)
        const rows=session.variables.exportConfig()
        rows.push({key:"raw",name:"扫码",deviceId:session.devicesData[2].id,kind:"自由协议",access:"RAW"})
        session.variables.loadConfig(rows)
        phase("Collector","已停止")
        session.devicesData=session.devicesData.map(d=>Object.assign({},d,{online:true}))
        toggle(1)
        phase("Traceability","运行中")
        source([
            "using Workbench.SDK; class Scanner : Extension { public override async Task OnStartAsync(){",
            "var ch=Devices.扫码枪.扫码; ch.FrameReceived += OnScan;",
            "await ch.StartAsync(); await ch.SendAsync(\"xyz\"); }",
            "private void OnScan(string barcode) => Events.Publish(\"扫码完成\", barcode);",
            "public override void OnStop() => Devices.扫码枪.扫码.FrameReceived -= OnScan; }"
        ].join("\n"))
        toggle(0)
        phase("Collector","运行中")
        tryVerify(()=>seen("收到条码 xyz"))
        toggle(0)
        phase("Collector","已停止")
        verify(!session.variables.live.terminal)
        compare(ui.engine.status("Traceability"),"运行中")
        toggle(1)
        phase("Traceability","已停止")
    }
    function cleanupTestCase(){ui.engine.shutdown()}
    Timer {
        id:respond
        property bool approve:false
        interval:80
        onTriggered:{
            const dialog=findChild(ui,"externalRequest")
            if(dialog && dialog.visible){
                if(approve)dialog.accept()
                else dialog.reject()
            }
        }
    }
    function external(op,approve) {
        respond.approve=approve
        respond.restart()
        const result=testDisk.ask(ui.disk.root(),JSON.stringify({op,id:"Traceability"}))
        verify(result.length>0,"未收到 Qt 回复 "+op)
        return JSON.parse(result)
    }
    function test_05_bridge() {
        verify(external("compile",false).error.includes("取消"))
        ui.engine.compile(1)
        phase("Traceability","已停止")
        verify(!ui.engine.workers.has("Traceability"))
        verify(external("start",false).error.includes("取消"))
        compare(ui.engine.status("Traceability"),"已停止")
        verify(external("start",true).running)
        phase("Traceability","运行中")
        const oldWorker=ui.engine.workers.get("Traceability")
        verify(external("restart",true).running)
        verify(ui.engine.workers.get("Traceability")!==oldWorker)
        verify(external("stop",true).ok)
        phase("Traceability","已停止")
    }
    function test_06_delegated_start() {
        field.show()
        const button=findChild(field.contentItem,"taskCenterButton")
        verify(!button.visible)
        ui.engine.operatorToggle(1)
        verify(!ui.engine.workers.has("Traceability"))
        const meta=Object.assign({},ui.info(1),{approved:ui.engine.hashFor(1)})
        ui.updateInfo(1,meta)
        verify(testDisk.write(ui.disk.root()+"/Traceability/Traceability/Traceability.cs","// unbuilt edit"))
        ui.engine.operatorToggle(1)
        phase("Traceability","运行中")
        compare(center.running,1)
        tryCompare(button,"visible",true)
        mouseClick(button)
        tryCompare(center,"opened",true)
        center.close()
        ui.engine.operatorToggle(1)
        phase("Traceability","已停止")
        tryCompare(button,"visible",false)
        verify(center.tasks.some(t=>t.id==="Traceability" && t.info.approved))
        field.hide()
        // Editing source doesn't affect a deployed version. Modifying the binary does.
        const version=ui.engine.deployments.Traceability.version
        verify(testDisk.write(ui.disk.runtime()+"/"+version+"/Traceability.dll","changed"))
        ui.engine.operatorToggle(1)
        phase("Traceability","失败")
        verify(session.journal.lastTask("Traceability").failed)
    }
}
