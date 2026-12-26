import QtQuick
import QtQuick.Controls
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

TestCase {
    name:"StudioTransport"
    when:windowShown
    QtObject {
        id:wire
        property int reads:0
        property var supportedProtocols:["raw-tcp","modbus-tcp"]
        signal deviceStateChanged(string id,string state,string message)
        signal variableResult(string id,string token,string operation,string value,string error)
        signal rawStateChanged(string id,string token,bool active,string error)
        signal rawFrame(string id,string token,string text,string hex)
        signal rawSent(string id,string token,int count,string error)
        function readVariable(id,token,row){++reads;variableResult(id,token,"read","42","")}
    }
    QtObject {
        id:store
        property string filePath:"local-test.json"
        function appendLog(level,source,message){}
        function loadAlarmHistory(){return []}
        function save(doc){return ""}
    }
    WorkbenchSession {id:session;runtime:wire;projectStore:store}
    StudioWindow {id:ui;workspace:session;persistent:false}
    readonly property var router:ui.engine.router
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
    function run(index,code) {
        const id=ui.projects[index].id
        verify(testDisk.write(ui.disk.root()+"/"+id+"/"+id+"/"+id+".cs","using Workbench.SDK;\n"+code))
        compare(testDisk.generate(ui.disk.root(),id),"")
        ui.toggleProject(index)
        phase(id,"运行中")
    }
    function stop(index) {
        ui.toggleProject(index)
        phase(ui.projects[index].id,"已停止")
        compare(Object.keys(router.statistics(ui.projects[index].id)).length,0)
    }
    function put(i,value,error="") {
        session.variables.live.readingApplied("v"+i,String(value),error,Date.now(),true)
    }
    function initTestCase(){
        const variables=[]
        for(let i=1;i<=2000;++i)variables.push({deviceId:"one",name:"点位"+i,key:"v"+i,address:String(40000+i),kind:"Int16",access:"RO"})
        session.applyDocument({devices:[{id:"one",name:"模拟",protocol:"modbus-tcp",endpoint:"localhost:2502"}],
            variables,lines:[],templates:[]})
        session.devicesData=session.devicesData.map(d=>Object.assign({},d,{online:true}))
        verify(ui.prepare())
    }
    function test_01_filtered_batch(){
        run(0,`public sealed class Selective : Extension {
            IDisposable? sub;
            int samples, changes;
            public override void OnInitialize(){
                var p=Variables.GetById<short>("v2");
                sub=Variables.Subscribe(new[]{p,p},s=> {
                    if(++samples==5) Log.Info("selective:"+s.Value);
                });
                p.ValueChanged+=Change;
                UI.AddCommand("取消订阅",()=>{ sub!.Dispose(); p.ValueChanged-=Change; });
            }
            void Change(short n){ if(++changes==2) Log.Info("change:"+n); }
        }`)
        run(1,`public sealed class Global : Extension {
            int n, wrong;
            public override void OnSample(Sample s) {
                if(s.Variable.Id!="v"+(n%2000+1) || (short)s.Value!=n/4000) ++wrong;
                if(++n==10000) Log.Info("ordered:"+n+"/"+wrong);
            }
        }`)
        run(2,`public sealed class OnlyErrors : Extension {
            public override void OnError(Error e) => Log.Info("error:"+e.Code+"/"+e.VariableId);
        }`)
        compare(router.statistics("Collector").keys,1)
        compare(router.statistics("Traceability").all,true)
        for(let pass=0;pass<5;++pass)for(let i=1;i<=2000;++i)put(i,Math.floor(pass/2))
        tryVerify(()=>seen("ordered:10000/0"),10000)
        tryVerify(()=>seen("selective:2") && seen("change:1"))
        const one=router.statistics("Collector"),all=router.statistics("Traceability"),none=router.statistics("MesReporter")
        console.log("10000 samples · selective/global/errors · records",one.readings,all.readings,none.readings,
                    "batches",one.batches,all.batches,none.batches)
        compare(one.readings,5)
        compare(all.readings,10000)
        compare(none.readings,0)
        verify(one.batches>=1 && one.batches<=5)
        verify(all.batches>=40 && all.batches<100)
        const bridge=ui.engine.bridge
        verify(bridge.trigger(bridge.actions.find(a=>a.title==="取消订阅")))
        tryVerify(()=>router.statistics("Collector").keys===0)
        put(2,"","模拟超时")
        tryVerify(()=>seen("error:PollFailed/v2"))
        compare(router.statistics("Collector").readings,5)
        compare(router.statistics("MesReporter").readings,1)
        compare(wire.reads,0)
        for(let i=0;i<3;++i)stop(i)
    }
    function test_02_callbacks(){
        run(0,`public sealed class Probe : Extension {
            public override void OnInitialize(){
                Log.Info("init:"+Thread.CurrentThread.GetApartmentState());
                Variables.GetById<short>("v2").ValueChanged+=OnValue;
                UI.AddCommand("窗口线程",()=>Log.Info("ui:"+Thread.CurrentThread.GetApartmentState()));
                Services.Register<int,int>("double",i=>2*i);
                Parallel.For(0,120,i=>Log.Info("record-"+i+"-ok"));
            }
            void OnValue(short n){
                var cached=Variables.GetById<short>("v1");
                Log.Info("cache="+cached.Value);
                var t=cached.ReadAsync();
                if(t.Wait(1500)) Log.Info("sync="+t.Result);
                Log.Info("service="+Services.CallAsync<int>(Project.Name,"double",7).Result);
                Log.Info("work:"+Thread.CurrentThread.GetApartmentState());
                Thread.Sleep(550);
                Log.Info("callback-end");
            }
        }`)
        verify(seen("init:STA"))
        for(let i=0;i<120;++i)verify(seen("record-"+i+"-ok"))
        put(1,7)
        put(2,9)
        tryVerify(()=>seen("work:MTA"),5000)
        verify(seen("cache=7"))
        verify(seen("sync=42"))
        verify(seen("service=14"))
        const bridge=ui.engine.bridge
        verify(bridge.trigger(bridge.actions.find(a=>a.title==="窗口线程")))
        tryVerify(()=>seen("ui:STA"))
        verify(!seen("callback-end"))
        tryVerify(()=>seen("慢回调") && seen("callback-end"))
        compare(wire.reads,1)
        compare(router.routeCount(),0)
        stop(0)
    }
}
