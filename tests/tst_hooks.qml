import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

TestCase {
    name:"OperationHooks"
    when:windowShown
    QtObject {
        id:wire
        property var writes:[]
        signal deviceStateChanged(string id,string state,string message)
        signal variableResult(string id,string token,string operation,string value,string error)
        signal rawStateChanged(string id,string token,bool active,string error)
        signal rawFrame(string id,string token,string text,string hex)
        signal rawSent(string id,string token,int count,string error)
        function readVariable(id,token,row){variableResult(id,token,"read","1","")}
        function pulseVariable(id,token,row,value,pulseMs){writeVariable(id,token,row,value)}
        function writeVariable(id,token,row,value){
            writes.push(row.key+"="+value)
            variableResult(id,token,"write","",id==="two" && String(value)==="24"?"模拟失败":"")
        }
    }
    QtObject {
        id:store
        property string filePath:"hook-test.json"
        property var saved:null
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
        function save(doc){saved=doc;return ""}
    }
    WorkbenchSession {id:session;runtime:wire;projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false}
    readonly property var flow:session.workflow
    readonly property var hooks:session.hooks
    function messages(){
        const text=[]
        for(let n=0;n<ui.outputModel.count;n++)text.push(ui.outputModel.get(n).body)
        return text.join("\n")
    }
    function waitFor(text){tryVerify(()=>messages().includes(text),5000,text)}
    function start(id,source){
        const root=ui.disk.root()
        verify(testDisk.write(root+"/"+id+"/"+id+"/"+id+".cs","using Workbench.SDK;\n"+source))
        compare(testDisk.generate(root,id),"")
        ui.toggleProject(ui.projects.findIndex(p=>p.id===id))
        tryVerify(()=>["运行中","失败"].includes(ui.engine.status(id)),45000)
        compare(ui.engine.status(id),"运行中",messages())
    }
    function initTestCase(){
        session.applyDocument({devices:["one","two"].map(id=>({id,name:id,protocol:"modbus-tcp",endpoint:"localhost:2502"})),
            variables:["one","two"].map(id=>({deviceId:id,key:id,name:"目标",address:"40001",kind:"Int16",access:"RW"})),
            lines:[{id:"L",name:"生产线",stations:["one","two"].map(id=>({id,name:id,deviceId:id,
                bindings:{start:id,stop:id,reset:id},paramBindings:{width:id},
                commands:{start:{value:"1"},stop:{value:"2"},reset:{value:"3"}}})),params:[{id:"width",name:"宽度"}]}],templates:[]})
        session.devicesData=session.devicesData.map(d=>Object.assign({},d,{online:true}))
        session.workspaceReady=true
        verify(ui.prepare())
        start("Collector",`
public sealed class Provider : Extension
{
    public override void OnInitialize()
    {
        Hooks.Before(Hooks.ParameterWrite, async e => {
            if (e.ParameterName!="宽度" || e.Targets.Length!=2 || await Devices.one.目标.ReadAsync()!=1)
                throw new Exception("上下文异常");
            switch(e.Value) {
                case "20": e.Cancel("未就绪"); break;
                case "21": throw new Exception("检查失败");
                case "22": e.Value="23"; break;
                case "25": case "26":
                    Log.Info("等待"+e.Value);
                    try { await Task.Delay(20000,e.Cancellation); }
                    catch(OperationCanceledException) { Log.Info("已取消"+e.Value); throw; }
                    break;
                case "27": await Task.Delay(150,e.Cancellation); break;
                case "31":
                    await Task.Delay(700);
                    try { await Devices.one.目标.WriteAsync(999); }
                    catch(CommunicationException) { Log.Info("过期写入被拒"); }
                    break;
            }
        },lineId:"L",targetId:"width");
        Hooks.Replace(Hooks.ParameterWrite, async e => {
            if(e.Value=="28")return e.Ok("自定义接管");
            if(e.Value=="29")return e.Fail("替代失败");
            var result=await e.NextAsync();
            if((await e.NextAsync()).Success)throw new Exception("二次转交成功");
            return result;
        });
        Hooks.After(Hooks.ParameterWrite, e => {
            Log.Info($"回执-{e.OriginalValue}-{e.Value}-{e.Success}-{e.Result!.Items?.Length}-{e.Result.Replaced}-{e.Result.Cancelled}");
            if(e.Value=="30")throw new Exception("通知失败");
            return Task.CompletedTask;
        });
        Hooks.Before(Hooks.VariableWrite, async e => {
            if(e.Value=="50")e.Value="51";
            if(e.Value=="52")e.Cancel("变量拦截");
            if(e.Value=="53")e.Value="invalid";
            if(e.Value=="54") {
                try { await Devices.one.目标.WriteAsync(9); }
                catch (CommunicationException) { Log.Info("递归被拒"); }
            }
        },targetId:"one");
        Hooks.After(Hooks.VariableWrite,e=>{Log.Info($"写入-{e.Value}-{e.Source}-{e.Success}");return Task.CompletedTask;});
        foreach (string action in new[]{Hooks.LineStart,Hooks.LineStop,Hooks.LineReset,Hooks.StationStart,Hooks.StationStop,Hooks.StationReset}) {
            Hooks.Before(action, async e=>{
                Log.Info("前-"+e.Action);
                if(e.Source=="延迟启动")await Task.Delay(1500,e.Cancellation);
            });
            Hooks.After(action, e=>{Log.Info($"后-{e.Action}-{e.Result!.Items!.Length}");return Task.CompletedTask;});
        }
        Hooks.Before("扫码完成",e=>{e.SetData(e.Read<string>()+"B");return Task.CompletedTask;},priority:10);
        Hooks.Before("扫码完成",e=>{e.SetData(e.Read<string>()+"A");return Task.CompletedTask;},priority:-5);
        Hooks.Replace("扫码完成",e=>e.NextAsync());
        Hooks.Replace("自定义包装",async e=>e.Ok((await e.NextAsync()).Read<int>()+1));
        Hooks.After("扫码完成",e=>{Log.Info("业务回执-"+e.Result!.Read<string>());return Task.CompletedTask;});
    }
}`)
        start("Traceability",`
public sealed class Client : Extension
{
    public override void OnInitialize()
    {
        UI.AddCommand("自定义",async ()=>{
            using(var check=Hooks.Before("扫码完成",e=>{e.Cancel("暂时拒绝");return Task.CompletedTask;})) {
                if(!(await Hooks.ExecuteAsync("扫码完成","PCB")).Cancelled)throw new Exception("注销前");
            }
            var r=await Hooks.ExecuteAsync("扫码完成","PCB",e=>Task.FromResult(e.Ok(e.Read<string>()+"C")));
            if((await Hooks.ExecuteAsync(Hooks.ParameterWrite,12)).Success)throw new Exception("伪造内置操作");
            if((await Hooks.ExecuteAsync("自定义包装",4)).Read<int>()!=5)throw new Exception("业务包装失败");
            Log.Info("业务返回-"+r.Read<string>());
            await Devices.one.目标.WriteAsync(50);
            var written=await Lines.生产线.Parameters.宽度.WriteAsync(22);
            Log.Info("SDK返回-"+written.Success);
        });
    }
}`)
    }
    function init(){wire.writes=[]}
    function parameter(value){
        let result=null
        compare(flow.parameter("L","width",String(value),true,(group,items)=>{result={group,items}}),"")
        tryVerify(()=>!!result,5000,String(value))
        return result
    }
    function test_01_complete(){
        compare(parameter(20).group.success,0)
        verify(parameter(21).group.details[0].includes("检查失败"))
        compare(wire.writes,[])
        compare(parameter(22).group.success,2)
        compare(wire.writes,["one=23","two=23"])
        waitFor("回执-22-23-True-2-False-False")
        compare(parameter(24).group.success,1)
        waitFor("回执-24-24-False-2-False-False")
        compare(parameter(28).group.replaced,true)
        compare(parameter(29).group.success,0)
        compare(wire.writes.length,4)
        compare(parameter(30).group.success,2)
        compare(wire.writes.length,6)
    }
    function test_02_matrix(){
        for(const station of ["","one"])for(const command of ["start","stop","reset"]){
            const name=(station?"工站":"整线")+flow.labels[command]
            let done=false
            compare(flow.execute("L",station,command,true,null,null,()=>{done=true}),"")
            tryVerify(()=>done)
            waitFor("前-"+name)
            waitFor("后-"+name+"-"+(station?1:2))
        }
        compare(wire.writes.length,9)
        verify(!messages().includes("写入-1-"))
    }
    function test_03_variables(){
        for(const value of [50,52,53,54]){
            let result=null
            verify(session.variables.requestCommand("one",value,0,e=>{result=e}))
            tryVerify(()=>result!==null)
            compare(!!result,value===52||value===53)
        }
        compare(wire.writes,["one=51","one=54"])
        waitFor("递归被拒")
        const rev=session.remoteRequest("state",{owner:"web"}).revision
        const result=session.remoteRequest("action",{owner:"web",kind:"write",revision:rev,id:"one",value:"52",confirmed:true})
        verify(!result.error,result.error||"")
        tryVerify(()=>session.bridge.receipts.web?.[0]?.detail==="变量拦截")
        waitFor("写入-52-浏览器操作-False")
    }
    function test_04_custom(){
        const bridge=ui.engine.bridge
        verify(bridge.trigger(bridge.actions.find(a=>a.title==="自定义")))
        waitFor("业务回执-PCBABC")
        waitFor("业务返回-PCBABC")
        waitFor("SDK返回-2")
        compare(wire.writes,["one=51","one=23","two=23"])
        compare(hooks.pendingCount,0)
        compare(hooks.callbacks.size,0)
    }
    function test_05_timeout(){
        hooks.timeoutMs=350
        verify(parameter(25).group.details[0].includes("超时"))
        waitFor("已取消25")
        verify(parameter(31).group.details[0].includes("超时"))
        waitFor("过期写入被拒")
        hooks.timeoutMs=10000
        compare(wire.writes,[])
        let done=false
        compare(flow.parameter("L","width","27",true,()=>{done=true}),"")
        compare(parameter(27).group.success,0)
        tryVerify(()=>done)
        compare(wire.writes.length,2)
    }
    function test_06_stop_pending_start(){
        let start=null,stop=null
        compare(flow.execute("L","","start",true,null,"延迟启动",g=>{start=g}),"")
        compare(flow.execute("L","","stop",false,null,"停止",g=>{stop=g}),"")
        tryVerify(()=>!!start && !!stop)
        compare(start.success,0)
        compare(stop.success,2)
        compare(wire.writes,["one=2","two=2"])
    }
    function test_07_offline(){
        let result=null
        compare(flow.parameter("L","width","26",true,g=>{result=g}),"")
        waitFor("等待26")
        ui.engine.stop("Collector")
        tryVerify(()=>!!result && !ui.engine.workers.has("Collector"))
        compare(result.success,0)
        verify(store.saved.operationHooks.length>0)
        verify(parameter(10).group.details[0].includes("未运行"))
        const document=session.document()
        session.applyDocument(document)
        verify(parameter(10).group.details[0].includes("未运行"))
        compare(wire.writes,[])
        compare(hooks.pendingCount,0)
        compare(hooks.callbacks.size,0)
        compare(hooks.activeCount,0)
    }
    function cleanupTestCase(){ui.engine.shutdown();tryVerify(()=>!ui.engine.workers.size)}
}
