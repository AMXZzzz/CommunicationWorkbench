import QtQuick
import QtTest
import QtQuick.Controls
import QtQuick.Window
import Workbench.Mes as Mes
import Workbench.Domain as Domain
import Workbench.Theme as Style

TestCase {
    id:test
    name:"LineParameterRelease"
    when:windowShown
    property var sent:[]
    property var connected:[]
    QtObject{
        id:disk;property var saved:[]
        function loadAlarmHistory(){return saved}
        function saveAlarmHistory(items){saved=items.slice();return ""}
    }
    Domain.MesWorkflow{
        id:flow;historyStore:disk
        requestConnection:id=>test.connected.push(id)
        submitWrite:(key,value,pulse,receipt)=>{test.sent.push({key:key,value:value,pulse:pulse,receipt:receipt});return true}
    }
    Component {id:windowType;ApplicationWindow{
        id:win;width:1280;height:800;visible:true
        Style.WorkbenchTheme{id:colors;themeId:"dark"}
        Mes.FieldMonitor{id:field;objectName:"field";anchors.fill:parent;theme:colors;activeWorkspace:true
            devices:flow.devices;rows:flow.rows;lines:flow.lines;submitWrite:flow.submitWrite}
    }}
    function clone(value){return JSON.parse(JSON.stringify(value))}
    function station(id){
        return {id:id,name:"工站 "+id,deviceId:id,bindings:{state:id+"s",start:id+"a",stop:id+"b",reset:id+"r"},
            commands:{start:{value:"1",mode:"pulse",pulseMs:70},stop:{value:"1",mode:"hold"},reset:{value:"1",mode:"hold"}},
            paramBindings:{speed:id+"p"},rules:id==="B"?[{id:"warn",name:"超限",threshold:"1",op:"==",variableKey:"Bw",severity:"alarm"}]:[]}
    }
    function reading(id,key,value){return {deviceId:id,key:id+key,name:id+key,address:"4000"+key,kind:"UInt16",access:"RW",period:1000,poll:true,
        value:value,updated:"12:00",lastReadValue:value,lastReadAt:Date.now()}}
    function init(){
        flow.activeWorkspace=false;flow.resetSession();sent=[];connected=[];disk.saved=[]
        flow.devices=["A","B"].map(id=>({id:id,online:true,protocol:"modbus-tcp",endpoint:"test-"+id}))
        flow.rows=["A","B"].reduce((all,id)=>all.concat(["s","a","b","r","w","p"].map(key=>reading(id,key,"0"))),[])
        flow.lines=[{id:"L",name:"总装",masterDeviceId:"A",mapping:["1","0","2"],params:[{id:"speed",name:"转速"}],rules:[],stations:[station("A"),station("B")]}]
        flow.activeWorkspace=true;flow.observe(Date.now())
    }
    function cleanup(){flow.activeWorkspace=false}
    function test_legacy_reference_does_not_affect_alarm() {
        const lines=clone(flow.lines)
        lines[0].stations[1].relatedKeys=["Bp"];flow.lines=lines
        sample("Bp","18");compare(flow.activeAlarms.length,0)
        sample("Bw","1");compare(flow.activeAlarms.length,1)
        verify(flow.activeAlarms[0].related===undefined)
        sample("Bw","0");compare(flow.activeAlarms.length,0);verify(flow.history[0].related===undefined)
    }
    function sample(key,value){flow.rows=flow.rows.map(r=>r.key===key?Object.assign({},r,{value:value,lastReadValue:value,lastReadAt:Date.now(),stale:false}):r);flow.observe(Date.now())}
    function setParamInput(input,value) {
        waitForRendering(input);mouseClick(input);tryCompare(input,"activeFocus",true);keyClick(Qt.Key_A,Qt.ControlModifier)
        for(const digit of value)keyClick(digit)
        compare(input.text,value)
    }
    function test_parameter_cards(){
        const line=clone(flow.lines[0])
        for(let i=1;i<=4;i++)line.params.push({id:"p"+i,name:"调宽设定值"+i})
        flow.lines=[line]
        const win=windowType.createObject(null)
        try {
            const grid=findChild(win.contentItem,"fieldParamGrid_L")
            for(const [width,count] of [[1280,4],[960,3],[700,2],[480,1]]){
                win.width=width
                tryCompare(grid,"columns",count)
                waitForRendering(grid)
                const first=grid.children[0]
                for(let i=0;i<5;i++){
                    const card=grid.children[i]
                    compare(card.x,(i%count)*(first.width+grid.spacing))
                    compare(card.y,Math.floor(i/count)*(first.height+grid.spacing))
                    verify(card.x+card.width<=grid.width)
                }
            }
        } finally {win.close();win.destroy();wait(20)}
    }
    function test_boolean_parameter(){
        flow.rows=flow.rows.map(r=>r.key.endsWith("p")?Object.assign({},r,{kind:"Bool"}):r)
        const win=windowType.createObject(null)
        try {
            const choice=findChild(win.contentItem,"fieldParamBool_L_speed")
            const send=findChild(win.contentItem,"fieldSendParam_L_speed")
            win.requestActivate();waitForRendering(send);tryVerify(()=>choice.visible && !send.enabled)
            for(const index of [2,1]){
                choice.activated(index)
                tryCompare(send,"enabled",true)
                compare(sent.length,0)
                mouseClick(send)
                compare(sent.length,2)
                verify(sent.every(s=>s.value===String(index-1)))
                sent.forEach(s=>s.receipt(""));sent=[]
                tryCompare(choice,"currentIndex",0)
            }
        } finally {win.close();win.destroy();wait(20)}
    }
    function test_line_parameter_button_replies_and_readback() {
        const line=clone(flow.lines[0])
        line.params[0].unit="rpm"
        line.stations.push({id:"C",name:"无此参数",deviceId:"C",bindings:{},paramBindings:{},rules:[]})
        flow.lines=[line]
        const win=windowType.createObject(null)
        try {
            win.requestActivate()
            const field=findChild(win.contentItem,"field"), key="L_speed"
            const input=findChild(field,"fieldParamInput_"+key),send=findChild(field,"fieldSendParam_"+key)
            const readback=findChild(field,"fieldParamReadback_"+key)
            tryVerify(()=>input.width>30 && send.visible)
            verify(!send.enabled);setParamInput(input,"42");mouseClick(send)
            compare(sent.map(s=>s.key).join(","),"Ap,Bp")
            verify(sent.every(s=>s.value==="42" && s.pulse===0))
            verify(!send.enabled);compare(input.text,"42")
            sent[0].receipt("");sent[1].receipt("超时")
            tryCompare(send,"enabled",true);compare(input.text,"42")
            compare(field.workflow.lastOutcome.success,1);verify(field.workflow.lastOutcome.details.join(" ").includes("工站 B · 超时"))
            mouseClick(send);compare(sent.length,4)
            sent[2].receipt("");sent[3].receipt("");tryCompare(input,"text","")
            compare(readback.text,"回读 0 rpm")
            sample("Ap","42");tryVerify(()=>readback.text.includes("不一致"));sample("Bp","42");tryCompare(readback,"text","回读 42 rpm")
            setParamInput(input,"54");mouseClick(send);compare(sent.length,6)
            setParamInput(input,"55");sent[4].receipt("");sent[5].receipt("");compare(input.text,"55")
        } finally {win.close();win.destroy();wait(20)}
    }
    function test_running_line_parameter_confirm_cancel_and_send() {
        const win=windowType.createObject(null)
        try {
            win.requestActivate()
            const field=findChild(win.contentItem,"field"), input=findChild(field,"fieldParamInput_L_speed")
            const send=findChild(field,"fieldSendParam_L_speed"),dialog=findChild(field,"fieldConfirm")
            tryVerify(()=>input.width>30 && send.visible)
            sample("As","1");setParamInput(input,"41");mouseClick(send)
            tryCompare(dialog,"opened",true);compare(sent.length,0);verify(field.confirmText.includes("工站 A"))
            verify(field.confirmText.includes("41"))
            mouseClick(findChild(dialog,"fieldConfirmCancel"));tryCompare(dialog,"visible",false);compare(sent.length,0);compare(input.text,"41")
            mouseClick(send);tryCompare(dialog,"opened",true);mouseClick(findChild(dialog,"fieldConfirmAccept"))
            tryCompare(dialog,"visible",false);compare(sent.length,2)
            sent[0].receipt("");sent[1].receipt("");tryCompare(input,"text","")
        } finally {win.close();win.destroy();wait(20)}
    }
}
