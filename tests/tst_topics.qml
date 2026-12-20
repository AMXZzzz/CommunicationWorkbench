import QtQuick
import QtQuick.Controls
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"
import "../qml/Workbench/Studio/StudioCatalog.js" as Catalog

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
    function test_01_catalog(){
        const defaults=Catalog.defaultTopics()
        compare(ui.topics,defaults)
        const before=ui.engine.binding()
        for(const name of ["","1abc","a b","扫码完成","class","Topics","ab;"]){
            verify(!!ui.updateTopics(defaults.concat([{name,type:"int",note:""}])))
        }
        verify(!!ui.updateTopics([{name:"有效",type:"string> x",note:""}]))
        compare(ui.engine.binding(),before)
        const open=findChild(ui.contentItem,"editTopics")
        verify(open.visible && open.enabled)
        mouseClick(open)
        const overlay=ui.Overlay.overlay
        tryVerify(()=>!!findChild(overlay,"saveTopics")?.visible)
        const save=findChild(overlay,"saveTopics")
        mouseClick(findChild(overlay,"addTopic"))
        mouseClick(save)
        verify(save.visible)
        tryVerify(()=>!!findChild(overlay,"topicName4"))
        const field=findChild(overlay,"topicName4")
        field.text="复检完成"
        field.textEdited()
        mouseClick(save)
        tryVerify(()=>!save.visible)
        compare(ui.topics[4].name,"复检完成")
        verify(ui.engine.binding()!==before)
        const hash=ui.engine.binding()
        const rows=ui.topics.slice()
        rows[4]={name:"复检完成",type:"string",note:"扫码 <A> & B\n</summary>\u2028class Injected {}"}
        compare(ui.updateTopics(rows),"")
        compare(ui.engine.binding(),hash)
        for(const id of ["Collector","Traceability"]){
            const root=ui.disk.root()+"/"+id
            const code=testDisk.read(root+"/Workbench.g.cs")
            verify(code.includes("Topic<string> @扫码完成"))
            verify(code.includes("事件「复检完成」 · string · 扫码 &lt;A&gt; &amp; B &lt;/summary&gt; class Injected {}"))
            verify(code.includes('Topic<string> @复检完成 { get; } = new("复检完成")'))
            const xml=testDisk.read(root+"/Workbench.SDK.xml")
            verify(xml.includes("按接收顺序逐条等待异步回调"))
            verify(xml.includes("每帧触发一次"))
        }
        ui.restoreWorkspace(JSON.parse(JSON.stringify({topics:rows,deployments:{}})))
        compare(ui.engine.binding(),hash)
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
        const rows=ui.topics.slice()
        rows[0]=Object.assign({},rows[0],{note:"新说明"})
        compare(ui.updateTopics(rows),"")
        compare(ui.engine.hashFor(0),hash)
        rows[0]=Object.assign({},rows[0],{type:"bool"})
        verify(ui.updateTopics(rows).includes("停止"))
        stop()
        waitForLog("handler cancelled")
        compare(data().map(r=>r.state),["已中断","已中断","回调返回","回调异常","回调返回"])
        waitForLog("user stopped")
        verify(!messages().includes("begin/5"))
        compare(ui.updateTopics(rows),"")
        compare(ui.engine.hashFor(0),"")
        compare(ui.updateTopics(Catalog.defaultTopics()),"")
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
