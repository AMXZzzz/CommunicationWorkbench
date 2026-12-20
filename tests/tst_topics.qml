import QtQuick
import QtQuick.Controls
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"
import "../qml/Workbench/Studio/Bindings.js" as Code
import Workbench.Editor

TestCase {
    name:"ExtensionTopics"
    when:windowShown
    QtObject {
        id:store
        property string filePath:"topics-test.json"
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
        function save(doc){return ""}
    }
    WorkbenchSession {id:session;runtime:null;projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false;visible:true;width:750;height:480}
    function initTestCase(){
        session.applyDocument({devices:[],variables:[],lines:[],templates:[]})
        session.workspaceReady=true
        verify(ui.prepare())
        shared=ui.disk.root()+"/Shared/Topics.cs"
    }
    function messages(){
        const result=[]
        for(let i=0;i<ui.outputModel.count;i++)result.push(ui.outputModel.get(i).body)
        return result.join("\n")
    }
    function waitForLog(text){
        tryVerify(()=>messages().includes(text),6000,text)
    }
    function start(source,expected="运行中"){
        verify(testDisk.write(ui.disk.root()+"/Collector/Collector/Collector.cs","using Workbench.SDK;\n"+source))
        ui.toggleProject(0)
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status("Collector")),45000)
        compare(ui.engine.status("Collector"),expected,messages())
    }
    function stop(){
        ui.engine.stop("Collector")
        tryVerify(()=>!ui.engine.workers.size)
    }
    property string shared
    property string original
    ExtensionWorkspace {id:older}
    function test_01_catalog(){
        verify(!findChild(ui.contentItem,"editTopics"))
        original=testDisk.read(shared)
        verify(original.includes("Topic<string> 扫码完成 = new(nameof(扫码完成))"))
        const source=original.trim().slice(0,-1)+
            '    /// <summary>第二次检验</summary>\n    public static readonly Topic<string> 复检完成 = new(nameof(复检完成));\n}\n'
        verify(testDisk.write(shared,source))
        verify(ui.prepare())
        compare(testDisk.read(shared),source)
        for(const id of ["Collector","Traceability","MesReporter"]){
            const root=ui.disk.root()+"/"+id
            verify(!testDisk.read(root+"/Workbench.g.cs").includes("class Topics"))
            const project=testDisk.read(root+"/"+id+"/"+id+".csproj")
            compare(project.split("../../Shared/Topics.cs").length,2)
            const xml=testDisk.read(root+"/Workbench.SDK.xml")
            verify(xml.includes("按接收顺序逐条等待异步回调"))
            verify(xml.includes("每帧触发一次"))
        }
        ui.openEventMonitor()
        tryVerify(()=>ui.monitor.topics.includes("复检完成"),10000,messages())
        const topic=ui.topics.find(t=>t.name==="复检完成")
        compare(topic.note,"第二次检验")
        compare(topic.type,"string")
        verify(testDisk.write(shared,original))
        tryVerify(()=>!ui.monitor.topics.includes("复检完成") && ui.monitor.topics.includes("扫码完成"),10000)
        verify(testDisk.write(shared,source))
        tryVerify(()=>ui.monitor.topics.includes("复检完成"),10000)
        ui.resetMonitor()
    }
    function test_01_existing_definitions(){
        compare(older.initialize("",true),"")
        const rows=[{name:"上料完成",type:"byte[]",note:"<A> & B\n</summary>\u2028class Injected {}"}]
        const path=older.root()+"/Shared/Topics.cs"
        compare(older.initializeTopics(Code.initialTopics(rows)),"")
        const code=testDisk.read(path)
        verify(code.includes("Topic<byte[]> 上料完成 = new(nameof(上料完成))"))
        verify(code.includes("&lt;A&gt; &amp; B &lt;/summary&gt; class Injected {}"))
        verify(!code.includes("扫码完成"))
        compare(older.initializeTopics("replacement"),"")
        compare(testDisk.read(path),code)
        verify(!Code.initialTopics([]).includes("Topic<"))
        const invalid=rows.concat(rows)
        let rejected=false
        try{Code.initialTopics(invalid)}catch(e){rejected=true}
        verify(rejected)
    }
    function test_01_export(){
        const target=ui.disk.root()+"/.."
        compare(ui.disk.exportSource("file:///"+target,"Collector"),"")
        compare(testDisk.read(target+"/Collector/Shared/Topics.cs"),testDisk.read(shared))
        const project=testDisk.read(target+"/Collector/Collector/Collector.csproj")
        verify(project.includes('Include="../Shared/Topics.cs"'))
        verify(!project.includes("../../Shared"))
    }
    function test_01_preserve_project(){
        const path=ui.disk.root()+"/Collector/Collector/Collector.csproj"
        const existing=testDisk.read(path).replace(/.*Shared\/Topics.cs.*\n/,"")
            .replace("</Project>","  <!-- 自定义引用 -->\n</Project>")
        verify(!existing.includes("Shared/Topics.cs"))
        verify(testDisk.write(path,existing))
        verify(ui.prepare())
        const linked=testDisk.read(path)
        verify(linked.includes("<!-- 自定义引用 -->"))
        compare(linked.split("../../Shared/Topics.cs").length,2)
        verify(ui.prepare())
        compare(testDisk.read(path),linked)
    }
    function test_02_compile_time(){
        start('public class Bad:Extension {public override void OnStart(){Topics.扫码完成.Publish(123); Topics.未知.Publish("x");}}',"失败")
        verify(messages().includes("CS1503"),messages())
        verify(messages().includes("CS0117"),messages())
    }
    function test_03_serial_and_stop(){
        start(`
public sealed class Receiver : Extension
{
    public override void OnStart()
    {
        Topics.复检完成.Subscribe(text => Log.Info("sync:" + text));
        var cancelled = Topics.复检完成.Subscribe(text => Log.Info("cancelled:" + text));
        cancelled.Dispose();
        Topics.复检完成.Publish("ok");
        Events.Publish("复检完成", 99);
        Topics.检测完成.Subscribe(Process);
        Topics.检测完成.Publish(1);
        Topics.检测完成.Publish(2);
        Topics.检测完成.Publish(3);
        Topics.检测完成.Publish(4);
        Topics.检测完成.Publish(5);
    }

    private async Task Process(int value)
    {
        Log.Info("begin/" + value);
        if (value == 4)
        {
            try { await Task.Delay(-1, Stopping); }
            finally { Log.Info("handler cancelled"); }
        }
        await Task.Delay(value == 1 ? 100 : 1, Stopping);
        if (value == 2) throw new Exception("sample failure");
        Log.Info("end/" + value);
    }

    public override void OnStop() => Log.Info("user stopped");
}`)
        waitForLog("begin/4")
        const history=ui.engine.history
        const data=()=>history.snapshot("检测完成","Collector","","").rows
        tryVerify(()=>data().length===5 && data()[0].state==="排队中")
        compare(data().map(r=>r.state),["排队中","执行中","回调返回","回调异常","回调返回"])
        const error=history.detail(data()[3].seq).deliveries[0]
        compare(error.detail,"sample failure")
        compare(error.method,"Process")
        verify(error.ms>0)
        compare(history.snapshot("复检完成","","issue","").rows[0].state,"类型不符")
        const text=messages()
        verify(text.includes("sync:ok") && !text.includes("cancelled:ok"))
        verify(text.includes("事件「复检完成」类型不匹配"))
        const steps=["begin/1","end/1","begin/2","sample failure","begin/3","end/3","begin/4"]
        let pos=-1
        for(const step of steps){
            const next=text.indexOf(step)
            verify(next>pos,text)
            pos=next
        }
        const hash=ui.engine.hashFor(0)
        // Editing a source file does not alter the running version or its startup plan.
        verify(testDisk.write(shared,original))
        verify(ui.prepare())
        compare(ui.engine.hashFor(0),hash)
        stop()
        waitForLog("handler cancelled")
        compare(data().map(r=>r.state),["已中断","已中断","回调返回","回调异常","回调返回"])
        waitForLog("user stopped")
        verify(!messages().includes("begin/5"))
        compare(ui.engine.hashFor(0),hash)
    }
    function test_03_shared_rebuild(){
        start('public sealed class Probe:Extension {public override void OnStart(){Log.Info(Topics.扫码完成.Name);}}')
        const first=ui.engine.deployments.Collector
        const worker=ui.engine.workers.get("Collector")
        verify(testDisk.write(shared,"public class Broken {"))
        ui.engine.restart(0)
        tryVerify(()=>!ui.engine.builds.size,45000)
        verify(ui.engine.workers.get("Collector")===worker)
        compare(ui.engine.deployments.Collector.version,first.version)
        verify(messages().includes("原版本继续运行"))
        verify(testDisk.write(shared,original.replace("new(nameof(扫码完成))",'new("新条码")')))
        ui.engine.restart(0)
        tryVerify(()=>ui.engine.workers.get("Collector")!==worker && ui.engine.status("Collector")==="运行中",45000)
        waitForLog("新条码")
        verify(ui.engine.deployments.Collector.sourceHash!==first.sourceHash)
        verify(ui.engine.deployments.Collector.version!==first.version)
        stop()
        verify(testDisk.write(shared,original))
    }
    function test_04_capacity(){
        start(`
public sealed class Slow : Extension
{
    public override void OnStart()
    {
        Topics.产品到位.Subscribe(async present => {
            Log.Info("bounded:" + present);
            await Task.Delay(-1, Stopping);
        }, capacity: 1);
        for(int i=0;i<8;++i) Topics.产品到位.Publish(true);
    }
}`)
        waitForLog("事件「产品到位」队列已满（1 条）")
        waitForLog("bounded:True")
        tryVerify(()=>ui.engine.history.snapshot("产品到位","","issue","队列已满").rows.length>=6)
        stop()
        compare(messages().split("bounded:True").length,2)
    }
    function cleanupTestCase(){ui.engine.shutdown()}
}
