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
        tryVerify(()=>ui.engine.status(id)===value || ui.engine.status(id)==="失败",15000)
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
    function test_01_semantic(){
        const pane=ui.codePane
        pane.editor.text="class A { void B() { var text=\"x\"; text.Sub"
        pane.editor.cursorPosition=pane.editor.length
        pane.suggest()
        tryVerify(()=>pane.matches.some(m=>m.name==="Substring"),15000)
        pane.editor.text="namespace Workshop; class A { void B(){ SampleFormatter.For"
        pane.editor.cursorPosition=pane.editor.length
        pane.suggest()
        tryVerify(()=>pane.matches.some(m=>m.name==="Format"),5000)
        pane.editor.text=ui.projects[0].source
        pane.dismiss()
    }
    function test_02_parallel(){
        ui.toggleProject(0)
        ui.toggleProject(1)
        phase("Traceability","运行中")
        phase("Collector","运行中")
        ui.toggleProject(0)
        phase("Collector","未启用")
        compare(ui.engine.status("Traceability"),"运行中")
        ui.toggleProject(2)
        phase("MesReporter","运行中")
        ui.toggleProject(2)
        phase("MesReporter","未启用")
        ui.codePane.editor.text="class Broken { public }"
        ui.toggleProject(0)
        phase("Collector","失败")
        verify(seen("CS"))
        compare(ui.engine.status("Traceability"),"运行中")
        ui.codePane.editor.text="using Workbench.SDK; class Fault : Extension {public override void OnStart(){Environment.Exit(7);} }"
        ui.toggleProject(0)
        phase("Collector","失败")
        verify(seen("退出码 7"))
        compare(ui.engine.status("Traceability"),"运行中")
        ui.codePane.editor.text=[
            "using Workbench.SDK; namespace Workshop; public class Collector: Extension {",
            "public override async Task OnStartAsync(){",
            "Devices.一号线.速度.ValueChanged += n => Log.Info(\"callback=\"+n);",
            "short n=await Devices.一号线.速度.ReadAsync();",
            "decimal temp=await Devices.一号线.温度.ReadAsync(); Log.Info(\"temp=\"+temp.ToString(System.Globalization.CultureInfo.InvariantCulture));",
            "await Devices.二号线.目标.WriteAsync((short)(n+1));",
            "try { await Devices.一号线.速度.WriteAsync((short)9); } catch(InvalidOperationException){ Log.Info(\"denied\"); }",
            "Events.Publish(\"扫码完成\",\"ABC123\"); }",
            "public override void OnStop(){Log.Info(\"stopped-hook\");} }"].join("\n")
        ui.toggleProject(0)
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
        ui.toggleProject(0)
        phase("Collector","未启用")
        verify(seen("stopped-hook"))
        ui.toggleProject(1)
        phase("Traceability","未启用")
    }
    function test_03_stop_timeout(){
        ui.codePane.editor.text="using Workbench.SDK; class Slow : Extension { public override void OnStop(){Thread.Sleep(Timeout.Infinite);} }"
        ui.toggleProject(0)
        phase("Collector","运行中")
        ui.toggleProject(0)
        phase("Collector","失败")
        verify(seen("停止超时"))
        compare(ui.engine.workers.size,0)
    }
    function test_04_config(){
        session.workspaceReady=true
        ui.codePane.editor.text="using Workbench.SDK; class Setup: Extension {public override async Task OnStartAsync(){var d=await Devices.AddAsync(new DeviceConfig(\"扫码枪\",\"raw-tcp\",\"127.0.0.1:9000\")); Log.Info(d.Name+\"-added\");} }"
        ui.toggleProject(0)
        phase("Collector","运行中")
        verify(seen("扫码枪-added"))
        compare(session.devicesData.length,3)
        compare(session.devicesData[2].autoConnect,false)
        const rows=session.variables.exportConfig()
        rows.push({key:"raw",name:"扫码",deviceId:session.devicesData[2].id,kind:"自由协议",access:"RAW"})
        session.variables.loadConfig(rows)
        phase("Collector","未启用")
        session.devicesData=session.devicesData.map(d=>Object.assign({},d,{online:true}))
        ui.toggleProject(1)
        phase("Traceability","运行中")
        ui.codePane.editor.text=[
            "using Workbench.SDK; class Scanner : Extension { public override async Task OnStartAsync(){",
            "var ch=Devices.扫码枪.扫码; ch.FrameReceived += OnScan;",
            "await ch.StartAsync(); await ch.SendAsync(\"xyz\"); }",
            "private void OnScan(string barcode) => Events.Publish(\"扫码完成\", barcode);",
            "public override void OnStop() => Devices.扫码枪.扫码.FrameReceived -= OnScan; }"
        ].join("\n")
        ui.toggleProject(0)
        phase("Collector","运行中")
        tryVerify(()=>seen("收到条码 xyz"))
        ui.toggleProject(0)
        phase("Collector","未启用")
        verify(!session.variables.live.terminal)
        compare(ui.engine.status("Traceability"),"运行中")
        ui.toggleProject(1)
        phase("Traceability","未启用")
    }
    function cleanupTestCase(){ui.engine.shutdown()}
    function test_05_delegated_start() {
        field.show()
        const button=findChild(field.contentItem,"taskCenterButton")
        verify(!button.visible)
        ui.engine.operatorToggle(1)
        verify(!ui.engine.workers.has("Traceability"))
        const meta=Object.assign({},ui.info(1),{approved:ui.engine.hashFor(1)})
        ui.updateInfo(1,meta)
        ui.engine.operatorToggle(1)
        phase("Traceability","运行中")
        compare(center.running,1)
        tryCompare(button,"visible",true)
        mouseClick(button)
        tryCompare(center,"opened",true)
        center.close()
        ui.engine.operatorToggle(1)
        phase("Traceability","未启用")
        tryCompare(button,"visible",false)
        verify(center.tasks.some(t=>t.id==="Traceability" && t.info.approved))
        field.hide()
        ui.book.edit("entry1",ui.book.sources.entry1+"\n// modified")
        ui.engine.operatorToggle(1)
        compare(ui.engine.status("Traceability"),"未启用")
        verify(session.journal.lastTask("Traceability").failed)
    }
}
