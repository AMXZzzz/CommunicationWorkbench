import QtQuick
import QtQuick.Controls
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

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
        entry=ui.disk.root()+"/Collector/Collector/Collector.cs"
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
        verify(testDisk.write(entry,"using Workbench.SDK;\n"+source))
        const result=testDisk.generate(ui.disk.root(),"Collector")
        if(expected==="失败")verify(result.includes("CS1503") && result.includes("CS0103"),result)
        else compare(result,"")
        ui.toggleProject(0)
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status("Collector")),45000)
        compare(ui.engine.status("Collector"),expected,messages())
    }
    function stop(){
        ui.engine.stop("Collector")
        tryVerify(()=>!ui.engine.workers.size)
    }
    property string entry
    function test_01_catalog(){
        verify(!findChild(ui.contentItem,"editTopics"))
        const root=ui.disk.root()
        compare(testDisk.read(root+"/Shared/Topics.cs"),"")
        for(const id of ["Collector","Traceability","MesReporter"]){
            const path=root+"/"+id+"/"
            const code=testDisk.read(path+id+"/"+id+".cs")
            const project=testDisk.read(path+id+"/"+id+".csproj")
            verify(!testDisk.read(path+"Workbench.g.cs").includes("class Topics"))
            verify(!project.includes("Shared") && !project.includes("ProjectReference"))
            verify(!code.includes("Topics."))
            compare(code.includes('private static readonly Topic<string> 扫码完成 = new("扫码完成");'),id!=="MesReporter")
            const xml=testDisk.read(path+"Workbench.SDK.xml")
            verify(xml.includes("按接收顺序逐条等待异步回调"))
            verify(xml.includes("每帧触发一次"))
        }
        ui.openEventMonitor()
        compare(ui.monitor.topics.length,0)
        ui.openEventMonitor("待发布事件")
        compare(ui.monitor.topics,["待发布事件"])
        ui.resetMonitor()
    }
    function test_01_export(){
        const target=ui.disk.root()+"/.."
        for(const id of ["Collector","Traceability"]){
            compare(ui.disk.exportSource("file:///"+target,id),"")
            const copy=target+"/"+id+"/"+id+"/"+id
            compare(testDisk.read(copy+".cs"),testDisk.read(ui.disk.root()+"/"+id+"/"+id+"/"+id+".cs"))
            verify(testDisk.read(copy+".cs").includes("Topic<string> 扫码完成"))
            const project=testDisk.read(copy+".csproj")
            verify(project.includes("../Workbench.SDK.dll") && !project.includes("Shared"))
            compare(testDisk.read(target+"/"+id+"/Shared/Topics.cs"),"")
        }
    }
    function test_01_preserve_project(){
        const path=entry+"proj"
        const code=testDisk.read(entry)
        const custom=testDisk.read(path).replace("</Project>",'  <PropertyGroup><Company>现场</Company></PropertyGroup>\n</Project>')
        const link='<ItemGroup><Compile Include="../../Shared/Topics.cs" Link="Topics.cs" /></ItemGroup>'
        const withoutImport=custom.replace('  <Import Project="../Workbench.g.targets" />\n','')
        verify(!withoutImport.includes("Workbench.g.targets"))
        verify(testDisk.write(path,withoutImport.replace("</Project>",link+"</Project>")))
        verify(ui.prepare())
        const synced=testDisk.read(path)
        compare(synced.replace('  <Import Project="../Workbench.g.targets" />\n',''),withoutImport)
        compare(synced.split("Workbench.g.targets").length,2)
        verify(ui.prepare())
        compare(testDisk.read(path),synced)
        compare(testDisk.read(entry),code)
    }
    function test_02_compile_time(){
        start('public class Bad:Extension {private static readonly Topic<string> 扫码完成 = new("扫码完成"); public override void OnInitialize(){扫码完成.Publish(123); 未知.Publish("x");}}',"失败")
        verify(messages().includes("请先在 VS 生成"),messages())
    }
    function test_03_serial_and_stop(){
        start(`
public sealed class Receiver : Extension
{
    private static readonly Topic<string> 复检完成 = new("复检完成");
    private static readonly Topic<int> 检测完成 = new("检测完成");
    public override void OnInitialize()
    {
        复检完成.Subscribe(text => Log.Info("sync:" + text));
        var cancelled = 复检完成.Subscribe(text => Log.Info("cancelled:" + text));
        cancelled.Dispose();
        复检完成.Publish("ok");
        Events.Publish("复检完成", 99);
        检测完成.Subscribe(Process);
        检测完成.Publish(1);
        检测完成.Publish(2);
        检测完成.Publish(3);
        检测完成.Publish(4);
        检测完成.Publish(5);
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

    public override void OnShutdown() => Log.Info("user stopped");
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
        verify(testDisk.write(entry,"// 未编译的编辑"))
        verify(ui.prepare())
        compare(ui.engine.hashFor(0),hash)
        stop()
        waitForLog("handler cancelled")
        compare(data().map(r=>r.state),["已中断","已中断","回调返回","回调异常","回调返回"])
        waitForLog("user stopped")
        verify(!messages().includes("begin/5"))
        compare(ui.engine.hashFor(0),hash)
    }
    function test_03_independent_rebuild(){
        const code='public sealed class Probe:Extension {private static readonly Topic<string> 扫码完成 = new("扫码完成"); public override void OnInitialize(){Log.Info(扫码完成.Name);}}'
        start(code)
        const first=ui.engine.deployments.Collector
        const peer=ui.disk.root()+"/Traceability/Traceability/Traceability.cs"
        const saved=testDisk.read(peer)
        verify(testDisk.write(peer,"public class Broken {"))
        const old=ui.engine.workers.get("Collector")
        ui.engine.restart(0)
        tryVerify(()=>ui.engine.workers.get("Collector")!==old && ui.engine.status("Collector")==="运行中",45000)
        compare(ui.engine.deployments.Collector.version,first.version)
        verify(messages().includes("复用版本 "+first.version.slice(0,12)))
        const worker=ui.engine.workers.get("Collector")
        verify(testDisk.write(entry,"public class Broken {"))
        ui.engine.restart(0)
        tryVerify(()=>!ui.engine.checks.size,45000)
        verify(ui.engine.workers.get("Collector")===worker)
        compare(ui.engine.deployments.Collector.version,first.version)
        verify(messages().includes("原版本继续运行"))
        verify(testDisk.write(entry,"using Workbench.SDK;\n"+code.replace('"扫码完成"','"新条码"')))
        compare(testDisk.generate(ui.disk.root(),"Collector"),"")
        ui.engine.restart(0)
        tryVerify(()=>ui.engine.workers.get("Collector")!==worker && ui.engine.status("Collector")==="运行中",45000)
        waitForLog("新条码")
        verify(ui.engine.deployments.Collector.version!==first.version)
        stop()
        verify(testDisk.write(peer,saved))
    }
    function test_04_capacity(){
        start(`
public sealed class Slow : Extension
{
    private static readonly Topic<bool> 产品到位 = new("产品到位");
    public override void OnInitialize()
    {
        产品到位.Subscribe(async present => {
            Log.Info("bounded:" + present);
            await Task.Delay(-1, Stopping);
        }, capacity: 1);
        for(int i=0;i<8;++i) 产品到位.Publish(true);
    }
}`)
        waitForLog("事件「产品到位」队列已满（1 条）")
        waitForLog("bounded:True")
        tryVerify(()=>ui.engine.history.snapshot("产品到位","","issue","队列已满").rows.length>=6)
        stop()
        compare(messages().split("bounded:True").length,2)
    }
    function test_05_lifecycle(){
        start(`
public sealed class Lifecycle : Extension
{
    public override void OnInitialize() => Log.Info("unexpected-sync-init");
    public override void OnShutdown() => Log.Info("unexpected-sync-cleanup");
    public override async Task OnInitializeAsync()
    {
        await Task.Yield();
        Events.Subscribe<string>("扫码完成", code => Log.Info("late-event/" + code));
        UI.AddMenuItem("测试", "发送条码", () => Events.Publish("扫码完成", "ABC"));
        Log.Info("init-finished");
    }
    public override async Task OnShutdownAsync()
    {
        await Task.Delay(30);
        if (Stopping.IsCancellationRequested) Log.Info("cleanup-finished");
    }
}`)
        verify(messages().includes("init-finished"))
        const bridge=ui.engine.bridge
        const send=()=>bridge.actions.find(a=>a.title==="发送条码")
        for(let i=1;i<=2;i++){
            tryVerify(()=>!!send() && bridge.enabled(send()))
            verify(bridge.trigger(send()))
            tryVerify(()=>messages().split("late-event/ABC").length===i+1)
            compare(ui.engine.status("Collector"),"运行中")
        }
        stop()
        compare(messages().split("init-finished").length,2)
        compare(messages().split("cleanup-finished").length,2)
        verify(!messages().includes("unexpected-sync-"))
        verify(!send())
    }
    function cleanupTestCase(){ui.engine.shutdown()}
}
