import QtQuick
import QtQuick.Controls
import QtTest
import Workbench.Shell
import Workbench.Theme
import "../qml/Workbench/Studio"

TestCase {
    name:"ExtensionFeatures"
    when:windowShown
    QtObject {
        id:wire
        property var writes:[]
        property var supportedProtocols:["modbus-tcp"]
        signal deviceStateChanged(string id,string state,string message)
        signal variableResult(string id,string token,string operation,string value,string error)
        signal rawStateChanged(string id,string token,bool active,string error)
        signal rawFrame(string id,string token,string text,string hex)
        signal rawSent(string id,string token,int count,string error)
        property int speedReads:0
        function readVariable(id,token,row){
            if(row.key!=="speed")return variableResult(id,token,"read",row.key==="state"?"1":"22","")
            // Keep the first of the concurrent SDK requests in flight while the others arrive.
            ++speedReads
            delayedRead.token=token
            delayedRead.start()
        }
        property int pulse:0
        function pulseVariable(id,token,row,value,pulseMs){pulse=pulseMs;writeVariable(id,token,row,value)}
        function writeVariable(id,token,row,value){writes.push(row.key+"="+value);variableResult(id,token,"write","","")}
    }
    Timer {
        id:delayedRead
        property string token
        interval:50
        onTriggered:wire.variableResult("one",token,"read",String([42,42,43,44,45][wire.speedReads-1]),"")
    }
    QtObject {
        id:store
        property string filePath:"extension-feature-test.json"
        property var alarms:[]
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
        function saveAlarmHistory(records){alarms=records;return ""}
        function save(doc){return ""}
    }
    QtObject {
        id:account
        property string user:"Engineer"
        property bool canConfigure:true
        property bool canOperate:true
    }
    WorkbenchSession {
        id:session;runtime:wire;projectStore:store
        property string latest:""
        onNotice:(message,level,source)=>latest=message
    }
    StudioWindow {id:ui;workspace:session;access:account;persistent:false}
    readonly property var bridge:ui.engine.bridge
    ApplicationWindow {
        id:field;visible:true;width:1100;height:760;color:colors.surface
        WorkbenchTheme {id:colors;themeId:"dark"}
        WorkbenchTitleBar {
            theme:colors;pageName:"现场监控";width:parent.width;captionButtonsWidth:0
            extensionBridge:ui.engine.bridge
            taskCount:center.active;taskErrors:center.errors;onOpenTasks:center.open()
        }
        TaskCenter {id:center;theme:colors;studio:ui;journal:session.journal;canOperate:account.canOperate}
    }
    function seen(text) {
        for(let n=0;n<ui.outputModel.count;n++)if(ui.outputModel.get(n).body.includes(text))return true
        return false
    }
    function logs(){
        for(let n=0;n<ui.outputModel.count;n++)console.log(ui.outputModel.get(n).body)
    }
    function phase(id,value) {
        tryVerify(()=>ui.engine.status(id)===value || ui.engine.status(id)==="失败",45000)
        if(ui.engine.status(id)!==value)logs()
        compare(ui.engine.status(id),value)
    }
    function source(id,text){verify(testDisk.write(ui.disk.root()+"/"+id+"/"+id+"/"+id+".cs","using Workbench.SDK;\n"+text))}
    function visual(root,name){
        if(root.objectName===name)return root
        for(const child of root.children){
            const found=visual(child,name)
            if(found)return found
        }
        return null
    }
    function click(name){
        const locate=()=>visual(field.Overlay.overlay,name) || visual(field.contentItem,name)
        tryVerify(()=>!!locate()?.visible,3000,name)
        waitForRendering(locate(),500)
        const control=locate()
        verify(control.enabled,name)
        if(name.startsWith("extensionButton"))verify(control.width>=70)
        mouseClick(control)
    }
    function act(title){
        const item=bridge.actions.find(a=>a.title===title)
        verify(!!item,title)
        verify(bridge.trigger(item))
    }
    function prompt(title){
        tryVerify(()=>bridge.prompt!==null || ui.engine.status("Collector")==="失败",6000)
        if(!bridge.prompt)logs()
        compare(bridge.prompt?.title,title,"prompt "+title)
    }
    function initTestCase(){
        session.applyDocument({devices:[{id:"one",name:"PLC",protocol:"modbus-tcp",endpoint:"localhost:2502"},
            {id:"two",name:"仪表",protocol:"modbus-tcp",endpoint:"localhost:2503"}],
            variables:[{deviceId:"one",name:"速度",key:"speed",address:"40001",kind:"Int16",access:"RO"},
                       {deviceId:"one",name:"目标",key:"target",address:"40002",kind:"Int16",access:"RW"},
                       {deviceId:"one",name:"状态",key:"state",address:"40003",kind:"Int16",access:"RO",poll:true,interval:2000},
                       {deviceId:"two",name:"温度",key:"temp",address:"40004",kind:"Int16",access:"RW"}],
            lines:[{id:"line",name:"一号线",stations:[{id:"st",name:"上板机",deviceId:"one",
                bindings:{start:"target",stop:"target",reset:"target",state:"state"},paramBindings:{width:"target"},
                commands:{start:{value:"1"},stop:{value:"2"},reset:{value:"3",mode:"pulse",pulseMs:150}},
                rules:[{id:"err",name:"设备报警",variableKey:"state",op:"==",threshold:"2",severity:"alarm"}]}],
                params:[{id:"width",name:"宽度",unit:"mm"},{id:"second",name:"宽度"}]},
                {id:"reserved",name:"Lines",stations:[],params:[]}],templates:[]})
        session.devicesData=session.devicesData.map(d=>Object.assign({},d,{online:true}))
        session.workspaceReady=true
        verify(ui.prepare())
        verify(testDisk.read(ui.disk.root()+"/Collector/Workbench.g.cs").includes("@宽度_2"))
        source("Traceability",`
public sealed class Provider : Extension
{
    public override void OnInitialize()
    {
        Services.Register<string,bool>("检查条码", text => text=="条码");
        Services.RegisterAsync<string,bool>("跨工程解除", (name,_)=>Alarms.ClearAsync(name,Lines.一号线.Stations.上板机));
        Services.Register<int,int>("异常", _ => throw new InvalidOperationException("业务失败"));
        Services.RegisterAsync<long,long>("并发", async (n,token) => {
            await Task.Delay(n%2==0?35:5,token);
            return n;
        });
        Services.RegisterAsync<string,bool>("等待", async (text,token) => {
            Log.Info("waiting-"+text);
            try { await Task.Delay(30000,token); }
            catch (OperationCanceledException) { Log.Info("cancel-"+text); throw; }
            return true;
        });
        var service=Services.Register<int,int>("临时", x=>x);
        service.Dispose();
    }
}`)
        source("Collector",`
public sealed class Client : Extension
{
    public override void OnAlarm(Alarm a) => Log.Info("raised-"+a.Name);
    public override void OnAlarmCleared(Alarm a) => Log.Info("ended-"+a.Name);
    static void Check(bool result,string why) { if(!result)throw new Exception(why); }
    public override async Task OnInitializeAsync()
    {
        var speed=Devices.PLC.速度;
        int count=0, changes=0;
        using(var samples=Variables.Subscribe(new[]{speed,speed},x=>count++))
        using(var sub=Variables.Subscribe(new[]{speed},x=>changes++,true))
        {
            var read=await Variables.ReadBatchAsync(speed,Devices.仪表.温度,speed);
            Check(read.Success && string.Join(",",read.Items.Select(r=>r.Value))=="42,22,42","read order");
            await Task.Delay(60);
        }
        var first=speed.ReadAsync();
        var second=speed.ReadWithResultAsync();
        var third=speed.ReadAsync();
        await Task.WhenAll(first,second,third);
        Check(first.Result==43 && second.Result.Value=="44" && third.Result==45,"separate manual reads");
        var write=await Variables.WriteBatchAsync((Devices.PLC.目标,12),(speed,13),(Devices.PLC.目标,14));
        Check(count==2 && changes==1,"subscription "+count+"/"+changes);
        Check(!write.Success && write.Items[0].Success && write.Items[1].Error?.Code=="AccessDenied" && write.Items[2].Success,"write failure");
        Log.Info("batch-ok");
        var project=Extensions.Traceability.Name;
        Check((await Services.GetAllAsync()).Count(s=>s.Project==project)==5,"discovery");
        Check(await Services.CallAsync<bool>(project,"检查条码","条码"),"rpc");
        const long large=9007199254740993;
        var replies=await Task.WhenAll(Enumerable.Range(0,6).Select(i=>Services.CallAsync<long>(project,"并发",large+i)));
        Check(replies.Select((r,i)=>r==large+i).All(x=>x),"rpc numbers");
        try { await Services.CallAsync<int>(project,"异常",1);throw new Exception(); }
        catch (WorkbenchException e) when (e.Code=="ServiceError" && e.Message=="业务失败") { }
        try { await Services.CallAsync<int>(project,"临时",1);throw new Exception(); }
        catch (WorkbenchException e) when (e.Code=="ServiceUnavailable") { }
        try { await Services.CallAsync<bool>(project,"等待","timeout",TimeSpan.FromMilliseconds(200));throw new Exception(); }
        catch (TimeoutException) { }
        using var cancel=new CancellationTokenSource(200);
        try { await Services.CallAsync<bool>(project,"等待","user",cancellationToken:cancel.Token);throw new Exception(); }
        catch (OperationCanceledException) { }
        Log.Info("rpc-ok");
        UI.AddCommand("重新扫码",async ()=> {
            if(await UI.ConfirmAsync("执行扫码？","扫码确认"))UI.Notify("扫码成功");
        });
        UI.AddMenuItem("维护","查看消息",async ()=> {
            var message=UI.ShowMessageAsync("设备信息");
            try { await UI.ConfirmAsync("并发请求"); throw new Exception("busy"); }
            catch (WorkbenchException e) when(e.Code=="Busy") { Log.Info("prompt-busy"); }
            await message;
            Log.Info("message-closed");
        });
        var removed=UI.AddCommand("删除",()=>{});
        removed.Dispose();
        UI.AddCommand("断开服务",async ()=> {
            try { await Services.CallAsync<bool>(project,"等待","stop"); }
            catch (WorkbenchException e) { Log.Info("provider-"+e.Code); }
        });
        var line=Lines.一号线;
        var st=line.Stations.上板机;
        Check(Lines.GetById(line.Id).GetStations().Single().Id==st.Id && line.GetParameters().Count==2,"line catalog");
        UI.AddCommand("产线测试",async ()=> {
            var alarm=await Alarms.RaiseAsync("扫码异常",st,"E01");
            var same=await Alarms.RaiseAsync("扫码异常",st);
            Check(!await Services.CallAsync<bool>(project,"跨工程解除","扫码异常"),"alarm ownership");
            Check((await Alarms.GetActiveAsync()).Length==1 && same.RaisedAt==alarm.RaisedAt,"dedup");
            try { await st.ResetAsync(); throw new Exception("unacked reset"); }
            catch (WorkbenchException e) when(e.Code=="Rejected") { }
            await alarm.AcknowledgeAsync();
            Check((await st.GetSnapshotAsync()).Alarms.Single().AckedAt!=0,"ack");
            var reset=await st.ResetAsync();
            Check(reset.Succeeded && reset.Items.Single().StationId==st.Id && reset.Items.Single().VariableId=="target","reset");
            Check(await Alarms.ClearAsync("扫码异常",st),"clear");
            Check((await Alarms.GetHistoryAsync()).Any(a=>a.Code=="E01"),"history");
            await Alarms.RaiseAsync("扫码异常",st);
            try { await alarm.AcknowledgeAsync(); throw new Exception("stale ack"); }
            catch (WorkbenchException e) when(e.Code=="Rejected") { }
            await Alarms.ClearAsync("扫码异常",st);
            try { await line.StartAsync(); throw new Exception("unexpected start"); }
            catch (WorkbenchException e) when(e.Code=="Cancelled") { }
            Check((await line.StopAsync()).Succeeded,"stop");
            Check((await st.GetSnapshotAsync()).Holding.Length==0,"one-shot line stop");
            Check((await st.StopAsync()).Succeeded,"station stop");
            Check((await st.GetSnapshotAsync()).Holding.Single()=="stop","hold");
            await st.CancelHoldAsync();
            Check((await line.GetSnapshotAsync()).Holding.Length==0,"cancel hold");
            await Devices.PLC.状态.ReadAsync();
            Check((await line.GetSnapshotAsync()).State=="run","state");
            Check((await line.Parameters.宽度.WriteAsync(138)).Succeeded,"param");
            Check((await line.Parameters.宽度.ReadAsync()).Details.Contains("上板机"),"readback");
            Log.Info("line-ok");
        });
        UI.AddCommand("退出清理",async ()=> {
            await Alarms.RaiseAsync("退出报警");
            await st.StopAsync();
            await st.StartAsync();
        });
    }
}`)
        verify(ui.prepare())
        for(const id of ["Traceability","Collector"])compare(testDisk.generate(ui.disk.root(),id),"")
        ui.toggleProject(1)
        phase("Traceability","运行中")
        ui.toggleProject(0)
        phase("Collector","运行中")
    }
    function test_01_communication(){
        verify(seen("batch-ok"))
        compare(wire.speedReads,5)
        const speed=session.variables.rowFor("speed")
        verify(!speed.poll)
        compare(speed.lastReadValue,"45")
        compare(wire.writes.join(","),"target=12,target=14")
        verify(seen("rpc-ok"))
        tryVerify(()=>seen("cancel-user") && seen("cancel-timeout"))
        compare(bridge.router.routeCount(),0)
        compare(bridge.actions.length,5)
    }
    function test_02_controls(){
        click("extensionMenuButton")
        click("extensionItem_Collector_2")
        prompt("扩展消息")
        tryVerify(()=>seen("prompt-busy"))
        click("extensionAccept")
        tryVerify(()=>seen("message-closed"))
        click("taskCenterButton")
        click("extensionButton_Collector_1")
        prompt("扫码确认")
        verify(!bridge.trigger(bridge.actions[0]))
        click("extensionAccept")
        tryCompare(session,"latest","扫码成功")
        center.close()
        tryVerify(()=>!bridge.actions[0].busy)
        account.canConfigure=false
        verify(!bridge.trigger(bridge.actions[0]))
        ui.updateInfo(0,Object.assign({},ui.info(0),{approved:ui.engine.hashFor(0)}))
        act("重新扫码")
        prompt("扫码确认")
        account.user="viewer"
        tryVerify(()=>!bridge.prompt)
        account.canOperate=false
        tryVerify(()=>!bridge.actions[0].busy)
        verify(!bridge.trigger(bridge.actions[0]))
        account.user="Engineer";account.canConfigure=true;account.canOperate=true
    }
    function test_03_production(){
        act("产线测试")
        prompt("确认复位")
        compare(wire.writes.length,2)
        click("extensionAccept")
        prompt("确认启动")
        verify(bridge.prompt.message.includes("整线仅下发一次"))
        click("extensionCancel")
        prompt("确认下发 宽度")
        verify(bridge.prompt.message.includes("138"))
        click("extensionAccept")
        tryVerify(()=>seen("line-ok") || !bridge.actions.find(a=>a.title==="产线测试").busy)
        if(!seen("line-ok"))logs()
        verify(seen("line-ok"))
        compare(wire.writes.join(","),"target=12,target=14,target=3,target=2,target=2,target=138")
        compare(store.alarms.length,2)
        compare(wire.pulse,150)
        verify(seen("raised-扫码异常") && seen("ended-扫码异常"))
        const live=session.variables.live,row=session.variables.rowFor("state")
        live.applyReading(row,"2","",Date.now(),true)
        tryVerify(()=>seen("raised-设备报警"))
        live.applyReading(row,"1","",Date.now(),true)
        tryVerify(()=>seen("ended-设备报警"))
    }
    function test_04_shutdown(){
        const hash=ui.engine.hashFor(0)
        session.lineRecords=session.lineRecords.map(l=>Object.assign({},l,{kpis:[{name:"产量",source:"constant",constant:"42"}]}))
        compare(ui.engine.hashFor(0),hash)
        compare(ui.engine.status("Collector"),"运行中")
        act("断开服务")
        tryVerify(()=>seen("waiting-stop"))
        ui.engine.stop("Traceability")
        phase("Traceability","已停止")
        tryVerify(()=>seen("provider-ServiceUnavailable"))
        compare(bridge.router.routeCount(),0)
        act("退出清理")
        prompt("确认启动")
        verify(bridge.prompt.message.includes("每 5 秒"))
        compare(session.workflow.holds.length,1)
        const written=wire.writes.length
        session.lineRecords=[]
        phase("Collector","已停止")
        compare(session.workflow.holds.length,0)
        compare(wire.writes.length,written)
        compare(session.workflow.activeAlarms.length,0)
        compare(store.alarms[0].reason,"扩展已停止")
        compare(bridge.prompt,null)
        compare(bridge.actions.length,0)
        compare(ui.engine.hashFor(0),"")
    }
    function cleanupTestCase(){ui.engine.shutdown();tryVerify(()=>!ui.engine.workers.size)}
}
