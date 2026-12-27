import QtQuick
import QtTest
import QtQuick.Controls
import QtQuick.Window
import Workbench.Mes as Mes
import Workbench.Domain as Domain
import Workbench.Theme as Style
import "../qml/Workbench/Domain/MesObservations.js" as Observations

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
    function test_five_device_states(){
        const line=clone(flow.lines[0]),station=line.stations[0]
        line.mapping=["2","0","3","1","4"]
        for(const [value,category,mode] of [
            ["0","stop","待机"],["1","run","手动"],["2","run","自动"],
            ["3","alarm",""],["4","run","老化"],["7","unknown",""]
        ]){
            flow.rows=flow.rows.map(r=>r.key==="As"?reading("A","s",value):r)
            const now=Date.now()
            compare(Observations.stationState(flow.catalog,line,station,now),category)
            compare(Observations.stationMode(flow.catalog,line,station,now,category),mode)
        }
        flow.rows=flow.rows.map(r=>r.key==="As"?reading("A","s","4"):r)
        flow.lines=[line]
        verify(flow.parameter("L","speed","42",false).includes("请确认"))
        compare(sent.length,0)
        compare(Observations.stationState(flow.catalog,line,station,Date.now()+60000),"unknown")
        line.mapping=["2","0","3"]
        compare(Observations.stationState(flow.catalog,line,station,Date.now()),"unknown")
    }
    function test_header_dispatch_by_station() {
        const lines=clone(flow.lines)
        const [a,b]=lines[0].stations
        a.commands.start={value:"1",mode:"hold"}
        b.commands.start={value:"1",mode:"pulse",pulseMs:300}
        b.bindings.stop=""
        a.bindings.reset=""
        flow.lines=lines
        flow.rows=flow.rows.map(r=>r.key==="Aa"?Object.assign({},r,{address:"400031"}):
            r.key==="Ba"?Object.assign({},r,{address:"400001.3",kind:"Bool"}):r)
        const win=windowType.createObject(null)
        try {
            win.requestActivate()
            const field=findChild(win.contentItem,"field"),header=findChild(field,"fieldLineHeader_L")
            const badge=findChild(header,"fieldCommandState"),dialog=findChild(field,"fieldConfirm")
            const buttons=["start","stop","reset"].map(c=>findChild(header,"fieldLine_"+c))
            const [start,stop,reset]=buttons
            waitForRendering(header)
            tryVerify(()=>buttons.every(b=>b.visible && b.enabled && b.width>=80 && b.height>=28))
            compare(buttons.map(b=>b.text),["一键启动","一键停止","一键复位"])
            function pos(item){return item.mapToItem(header,0,0)}
            function checkRow(){
                verify(pos(start).x>=0 && pos(reset).x+reset.width<=header.width)
                verify(pos(start).x+start.width<pos(stop).x && pos(stop).x+stop.width<pos(reset).x)
                verify(pos(start).y>=0 && pos(start).y+start.height<=header.height)
            }
            checkRow()
            verify(pos(start).x>pos(badge).x+badge.width)
            field.canOperate=false
            verify(buttons.every(b=>!b.enabled && b.disabledReason.includes("权限")))
            mouseClick(stop);compare(sent.length,0)
            field.canOperate=true
            tryCompare(start,"enabled",true)
            mouseClick(start);tryCompare(dialog,"opened",true);compare(sent.length,0)
            verify(field.confirmText.includes("[400031]") && field.confirmText.includes("[400001.3]"))
            verify(field.confirmText.includes("仅下发一次") && !field.confirmText.includes("5 秒"))
            mouseClick(findChild(dialog,"fieldConfirmAccept"));tryCompare(dialog,"visible",false)
            compare(sent.map(s=>[s.key,s.value,s.pulse]),[["Aa","1",0],["Ba","1",300]])
            verify(!start.enabled && stop.enabled && !reset.enabled)
            for(const s of sent)s.receipt("")
            compare(field.workflow.holds.length,0)
            sent=[]
            win.width=480
            tryVerify(()=>pos(start).y>pos(badge).y+badge.height)
            checkRow()
            mouseClick(stop);compare(dialog.visible,false)
            compare(sent.map(s=>s.key),["Ab"]);sent.shift().receipt("")
            compare(field.workflow.holds.length,0)
            mouseClick(reset);tryCompare(dialog,"opened",true);compare(sent.length,0)
            mouseClick(findChild(dialog,"fieldConfirmAccept"));tryCompare(dialog,"visible",false)
            compare(sent.map(s=>s.key),["Br"]);sent.shift().receipt("")
            sample("Bw","1");field.workflow.observe(Date.now())
            verify(!reset.enabled && reset.disabledReason.includes("报警"))
        } finally {win.close();win.destroy();wait(20)}
    }
    Component {id:journalFixture; Domain.TaskJournal{}}
    function test_audit_failed_batch_survives(){
        const journal=createTemporaryObject(journalFixture,test)
        const messages=[]
        let fail=true
        journal.store={appendActions:batch=>{
            if(fail)return "IO error"
            for(const r of batch)messages.push(r.message)
            return ""
        }}
        journal.record(null,"写入","first")
        compare(journal.flush(),"IO error")
        compare(journal.unsaved,1)
        journal.record(null,"写入","second")
        fail=false
        tryCompare(journal,"unsaved",0,2000)
        compare(journal.error,"")
        compare(messages,["first","second"])
        journal.flush()
        compare(messages.length,2)
    }
    function offlineStart(stationId){
        flow.rows=flow.rows.map(r=>Object.assign({},r,{period:30000}))
        flow.devices=flow.devices.map(d=>Object.assign({},d,{online:false}))
        compare(flow.execute("L",stationId,"start",true),"")
        return Math.max(...flow.initialConnections.map(w=>w.until))
    }
    function onlineAgain(){
        flow.devices=flow.devices.map(d=>Object.assign({},d,{online:true}))
        sample("As","0")
    }
    function test_expired_and_failed_start_never_rearms(){
        const deadline=offlineStart("A")
        flow.service(deadline+1)
        verify(flow.lastOutcome.firstError.includes("超时"))
        compare(flow.holds.length,0)
        onlineAgain()
        for(let i=1;i<=3;++i)flow.service(deadline+i*5000)
        compare(sent.length,0)
        compare(flow.execute("L","A","start",true),"")
        flow.service(Date.now()+7000)
        compare(sent.length,1)
        sent[0].receipt("写入未确认")
        compare(flow.holds.length,0)
        flow.service(Date.now()+13000)
        compare(sent.length,1)
    }
    function test_connection_deadline_precedes_online(){
        for(const stationId of ["A",""]){
            const deadline=offlineStart(stationId)
            onlineAgain()
            flow.service(deadline+(stationId?0:1))
            compare(sent.length,0)
            compare(flow.pendingGroups,0)
            compare(flow.holds.length,0)
            verify(flow.lastOutcome.firstError.includes("超时"))
        }
    }
    function test_late_failure_cannot_remove_new_hold(){
        flow.rows=flow.rows.map(r=>Object.assign({},r,{period:30000}))
        compare(flow.execute("L","A","start",true),"")
        compare(flow.execute("L","A","start",true),"")
        sent[1].receipt("")
        sent[0].receipt("旧操作失败")
        flow.service(Date.now()+6000)
        compare(sent.length,3)
        flow.cancelHold("L","A")
        sent[2].receipt("")
        compare(flow.holds.length,0)
        flow.service(Date.now()+13000)
        compare(sent.length,3)
    }
    function test_logout_invalidates_pending_and_held_start() {
        const win=windowType.createObject(null)
        try{
            const field=findChild(win.contentItem,"field"),dialog=findChild(field,"fieldConfirm")
            field.requestConnection=id=>test.connected.push(id)
            field.actor="Operator"
            function start(){
                field.perform(flow.lines[0],flow.lines[0].stations[0],"start")
                tryCompare(dialog,"opened",true)
                mouseClick(findChild(dialog,"fieldConfirmAccept"))
                tryCompare(dialog,"visible",false)
            }
            flow.devices=flow.devices.map(d=>Object.assign({},d,{online:false}))
            start()
            compare(connected.length,1)
            field.resetView();field.actor="";field.canOperate=false
            flow.devices=flow.devices.map(d=>Object.assign({},d,{online:true}))
            field.workflow.service(Date.now())
            compare(sent.length,0)
            compare(field.workflow.pendingGroups,0)
            field.actor="Operator";field.canOperate=true
            start()
            compare(sent.length,1)
            sent[0].receipt("")
            compare(field.workflow.holds.length,1)
            field.actor="Other"
            field.workflow.service(Date.now()+6000)
            compare(field.workflow.holds.length,0)
            compare(sent.length,1)
        }finally{win.close();win.destroy()}
    }
    function test_ambiguous_retry_is_terminal_and_traceable() {
        compare(flow.execute("L","A","start",true),"")
        sent[0].receipt("")
        const request=flow.lastOutcome.request
        verify(!!request)
        flow.service(Date.now()+5100)
        compare(sent.length,2)
        compare(sent[1].receipt.request,request)
        sent[1].receipt("脉冲复位未确认")
        compare(flow.holds.length,0)
        compare(flow.lastOutcome.request,request)
        compare(flow.lastOutcome.success,0)
        verify(flow.lastOutcome.firstError.includes("复位未确认"))
        flow.service(Date.now()+11000)
        compare(sent.length,2)
    }
    function test_only_single_station_retries_when_state_does_not_follow() {
        const lines=clone(flow.lines)
        lines[0].stations[1].commands.start.value="7"
        flow.lines=lines
        flow.rows=flow.rows.map(r=>Object.assign({},r,{period:30000}))
        for(const command of ["start","stop"]){
            const state=command==="start"?"0":"1"
            sample("As",state);sample("Bs",state)
            sent=[]
            compare(flow.execute("L","",command,true),"")
            compare(sent.map(s=>s.value),command==="start"?["1","7"]:["1","1"])
            for(const write of sent)write.receipt("")
            compare(flow.holds.length,0)
            flow.service(Date.now()+6000)
            flow.service(Date.now()+12000)
            compare(sent.length,2)
            compare(flow.execute("L","A",command,true),"")
            sent[2].receipt("")
            compare(flow.holds.length,1)
            flow.service(Date.now()+6000)
            compare(sent.length,4)
            compare(sent[3].key,sent[2].key)
            sent[3].receipt("")
            flow.cancelHold("L","A")
        }
    }
    function test_optional_commands_by_station() {
        const lines=clone(flow.lines),line=lines[0]
        line.stations[0].bindings={state:"As",start:"Aa",stop:"Ab"}
        line.stations[1].bindings={reset:"Br"}
        flow.lines=lines
        compare(Observations.lineState(flow.catalog,line,Date.now()),"stop")
        compare(flow.targets("L","","start").map(t=>t.stationId),["A"])
        compare(flow.targets("L","B","start").length,0)
        verify(flow.execute("L","B","start",true).length>0)
        compare(sent.length,0)
        for(const [command,key] of [["start","Aa"],["stop","Ab"],["reset","Br"]]){
            const results=[]
            compare(flow.execute("L","",command,true,null,null,(group,items)=>results.push(items)),"")
            compare(sent.length,1)
            const write=sent.shift()
            compare(write.key,key)
            write.receipt("")
            compare(flow.lastOutcome.total,1)
            compare(flow.lastOutcome.success,1)
            compare(results[0].map(item=>item.variableId),[key])
        }
        compare(flow.holds.length,0)
        compare(connected.length,0)
        compare(flow.targets("L","","","10","speed").length,2)
    }
    function test_monitor_only_and_invalid_points() {
        const lines=clone(flow.lines),line=lines[0]
        line.stations[0].bindings={}
        line.stations[1].bindings={state:"",start:"",stop:"",reset:""}
        flow.lines=lines
        compare(Observations.commandBadge(flow.catalog,line,[],Date.now()),"未采集状态")
        compare(Observations.controlGuide(flow.catalog,line),null)
        for(const cmd of ["start","stop","reset"]){
            compare(flow.targets("L","",cmd).length,0)
            verify(flow.execute("L","",cmd,true).length>0)
        }
        compare(sent.length,0)
        compare(flow.pendingGroups,0)
        const broken=clone(lines)
        broken[0].stations[0].bindings.start="Aa"
        broken[0].stations[1].bindings.start="deleted"
        flow.lines=broken
        compare(flow.execute("L","","start",true),"")
        compare(sent.length,1)
        compare(flow.holds.length,0)
        sent[0].receipt("")
        compare(flow.lastOutcome.total,2)
        compare(flow.lastOutcome.success,1)
        verify(flow.lastOutcome.details.join("").includes("失效"))
    }
    function test_line_stop_supersedes_start_only_station() {
        const lines=clone(flow.lines)
        lines[0].stations[0].bindings.stop=""
        lines[0].stations[1].bindings.start=""
        flow.lines=lines
        const devices=clone(flow.devices)
        devices[0].online=false
        flow.devices=devices
        compare(flow.execute("L","","start",true),"")
        compare(connected,["A"])
        compare(flow.holds.length,0)
        compare(flow.execute("L","","stop",false),"")
        compare(flow.holds.length,0)
        compare(sent.length,1)
        compare(sent[0].key,"Bb")
        sent[0].receipt("")
        flow.devices=devices.map(d=>Object.assign({},d,{online:true}))
        flow.service(Date.now())
        compare(flow.pendingGroups,0)
        compare(sent.length,1)
        compare(flow.lastOutcome.total,1)
        compare(flow.lastOutcome.success,1)
    }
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
    function test_compact_parameter_layout(){
        const line=clone(flow.lines[0])
        line.params[0]={id:"width",name:"宽度",unit:"mm",precision:1}
        for(const s of line.stations)s.paramBindings={width:s.id+"p"}
        flow.lines=[line]
        const win=windowType.createObject(null)
        try {
            win.requestActivate()
            const grid=findChild(win.contentItem,"fieldParamGrid_L")
            const label=findChild(grid,"fieldParamLabel_L_width"),input=findChild(grid,"fieldParamInput_L_width")
            const send=findChild(grid,"fieldSendParam_L_width")
            function x(item){return item.mapToItem(grid,0,0).x}
            function y(item){return item.mapToItem(grid,0,0).y}
            waitForRendering(grid)
            const header=findChild(win.contentItem,"fieldLineHeader_L")
            const metrics=findChild(win.contentItem,"fieldLineMetrics_L")
            const configure=findChild(win.contentItem,"fieldConfigureLine")
            verify(Observations.hasStatePoint(line))
            verify(!metrics.visible)
            compare(findChild(win.contentItem,"fieldConfigureParams_L"),null)
            verify(configure.visible && configure.text==="配置产线")
            const gap=-y(header)-header.height
            verify(gap>0 && gap<48,"No timer row above the width input, gap "+gap)
            const field=findChild(win.contentItem,"field")
            const guide=findChild(field,"fieldControlGuide")
            const online=flow.devices
            flow.devices=online.map(d=>Object.assign({},d,{online:false}))
            tryVerify(()=>guide.visible && guide.width>100)
            waitForRendering(grid)
            compare(-y(header)-header.height,gap)
            field.canConfigure=false
            verify(!configure.visible && !guide.visible)
            waitForRendering(grid)
            compare(-y(header)-header.height,gap)
            flow.devices=online
            field.canConfigure=true
            verify(grid.width>1000 && input.width>=100 && input.width<=160, "editor width " + input.width)
            verify(!label.truncated && x(label)+label.width<=x(input))
            compare(findChild(grid,"fieldParamReadback_L_width"),null)
            verify(x(input)+input.width<=x(send) && x(send)+send.width<=368)
            compare(grid.children[0].width-x(send)-send.width,12)
            const sendX=x(send)
            setParamInput(input,"160")
            sample("Ap","220")
            waitForRendering(grid)
            compare(x(send),sendX)
            win.width=340
            tryVerify(()=>grid.width<308 && y(input)>=y(label)+label.height)
            verify(x(label)+label.width<=grid.width && !label.truncated)
            verify(x(input)+input.width<=x(send) && x(send)+send.width<=grid.width)
            win.width=1480
            tryVerify(()=>grid.width>1200 && x(send)===sendX)
            compare(input.text,"160")
            compare(sent.length,0)
        } finally {win.close();win.destroy();wait(20)}
    }
    function test_line_summary_only_for_metrics_or_guidance(){
        const line=clone(flow.lines[0])
        line.params=[]
        line.kpis=[{id:"goal",name:"计划",source:"constant",constant:120}]
        flow.lines=[line]
        const win=windowType.createObject(null)
        try {
            const field=findChild(win.contentItem,"field")
            const info=findChild(field,"fieldLineInfo_L")
            waitForRendering(info)
            verify(!findChild(field,"fieldParamGrid_L").visible)
            verify(info.visible && findChild(info,"fieldKpi_goal").visible)
            compare(findChild(info,"fieldKpi_goal").text,"120")
            flow.lines=[Object.assign({},line,{kpis:[]})]
            tryVerify(()=>findChild(field,"fieldLineInfo_L")?.visible===false)
            flow.devices=flow.devices.map(d=>Object.assign({},d,{online:false}))
            tryVerify(()=>findChild(field,"fieldControlGuide").visible)
            field.canConfigure=false
            verify(!findChild(field,"fieldLineInfo_L").visible)
        } finally {win.close();win.destroy();wait(20)}
    }
    function test_parameter_cards(){
        const line=clone(flow.lines[0])
        for(let i=1;i<=4;i++)line.params.push({id:"p"+i,name:"调宽设定值"+i})
        flow.lines=[line]
        const win=windowType.createObject(null)
        try {
            const grid=findChild(win.contentItem,"fieldParamGrid_L")
            for(const [width,count] of [[2160,4],[1280,4],[960,3],[700,2],[480,1]]){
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
    function test_monitor_receipt_bar_data(){
        return [{tag:"wide",width:1280},{tag:"medium",width:920},{tag:"narrow",width:480}]
    }
    function test_monitor_receipt_bar(data){
        const line=clone(flow.lines[0])
        line.params[0].unit="rpm"
        flow.lines=[line]
        const win=windowType.createObject(null,{width:data.width})
        try {
            win.requestActivate()
            const field=findChild(win.contentItem,"field"), workflow=field.workflow
            const bar=findChild(field,"fieldOutcomeBar"), summary=findChild(bar,"fieldOutcomeSummary")
            const toggle=findChild(bar,"fieldOutcomeToggle"), details=findChild(bar,"fieldOutcomeDetails")
            const dismiss=findChild(bar,"fieldOutcomeDismiss"), collapse=findChild(bar,"fieldOutcomeCollapse")
            const input=findChild(field,"fieldParamInput_L_speed"), send=findChild(field,"fieldSendParam_L_speed")
            function bounds(item){return item.mapToItem(field,0,0,item.width,item.height)}
            waitForRendering(field)
            verify(!bar.visible && !bar.hasOutcome && !toggle.visible)
            compare(field.receiptClearance,0)
            const freeze=findChild(field,"fieldFreeze"), resume=findChild(field,"fieldUnfreezeNow")
            const banner=findChild(field,"fieldFrozenBanner")
            const fixed=[findChild(field,"fieldOverview"),input,send,findChild(field,"fieldStation_A")]
            const initial=fixed.map(bounds)
            verify(initial[0].y < 80, "Idle receipt must take no layout space")
            function verifyFixed(){
                waitForRendering(field,500)
                compare(fixed.map(bounds),initial)
            }
            function checkFreeze(){
                verify(freeze.visible && !banner.visible)
                freeze.clicked()
                verifyFixed()
                verify(banner.visible && resume.visible && !freeze.visible)
                verify(bounds(resume).y+resume.height<=bounds(bar).y)
                verify(bounds(resume).x>=0 && bounds(resume).x+resume.width<=field.width,
                       "Resume button "+bounds(resume)+" outside monitor width "+field.width)
                verify(resume.Accessible.description.includes("冻结"))
                resume.clicked()
                verifyFixed()
                verify(freeze.visible && !banner.visible)
            }
            checkFreeze()
            setParamInput(input,"160")
            mouseClick(send)
            compare(sent.length,2)
            verify(bar.visible && bar.pending && !bar.failed && !toggle.visible && !collapse.running)
            tryVerify(()=>bounds(bar).y+bar.height===field.height-14)
            compare(bounds(bar).x*2+bar.width,field.width)
            verify(bar.width<=640 && bar.width<=field.width-32 && bar.color.a===1)
            verify(summary.text.includes("160 rpm") && summary.text.includes("总装"))
            verifyFixed()
            sent[0].receipt("")
            verify(bar.status.includes("1/2") && bar.pending)
            verifyFixed()
            sent[1].receipt("")
            tryVerify(()=>!bar.pending && !bar.failed && toggle.visible)
            verify(bar.status.includes("写入已确认") && bar.status.includes("2/2"))
            verify(!summary.text.includes("工站") && !details.visible)
            verifyFixed()
            checkFreeze()
            verify(bar.visible && bar.status.includes("2/2"))
            mouseClick(toggle)
            tryVerify(()=>details.visible && bar.expanded)
            verify(!collapse.running)
            verify(bounds(details).y+details.height<bounds(bar).y)
            verify(bounds(details).x>=0 && bounds(details).x+details.width<=field.width)
            verify(details.text.includes("工站 A") && details.text.includes("工站 B"))
            compare(details.text.includes("160 rpm"),summary.truncated)
            verifyFixed()
            mouseClick(toggle)
            tryVerify(()=>!bar.expanded)
            verifyFixed()

            mouseClick(toggle)
            tryVerify(()=>bar.expanded)
            compare(workflow.parameter("L","speed","200",true),"")
            verify(!bar.expanded && !details.visible)
            sent[2].receipt("")
            sent[3].receipt("通信超时")
            verify(bar.failed && bar.status.includes("部分失败") && !collapse.running)
            verify(summary.text.startsWith("工站 B · 通信超时"))
            verifyFixed()
            mouseClick(dismiss)
            verify(!bar.visible && bar.hasOutcome)
            compare(workflow.lastOutcome.success,1)
            verifyFixed()
            compare(workflow.execute("L","A","reset",true),"")
            sent[4].receipt("设备离线")
            verify(bar.visible && bar.failed && bar.status.includes("失败") && !collapse.running)
            verify(summary.text.includes("工站 A") && summary.text.includes("复位"))
            verify(!summary.text.includes("通信超时"))
            workflow.resetSession()
            verify(!bar.visible && !bar.hasOutcome && !bar.expanded && !toggle.visible)
            verifyFixed()
        } finally {win.close();win.destroy();wait(20)}
    }
    function test_monitor_receipt_collapse_and_restore(){
        const win=windowType.createObject(null)
        try {
            const field=findChild(win.contentItem,"field"), bar=findChild(field,"fieldOutcomeBar")
            const timer=findChild(bar,"fieldOutcomeCollapse"), restore=findChild(bar,"fieldOutcomeRestore")
            const toggle=findChild(bar,"fieldOutcomeToggle"), station=findChild(field,"fieldStation_A")
            win.requestActivate()
            waitForRendering(field)
            const initial=station.mapToItem(field,0,0)
            compare(timer.interval,6000)
            timer.interval=180
            compare(field.workflow.parameter("L","speed","160",true),"")
            sent[0].receipt("")
            verify(bar.pending && !timer.running)
            sent[1].receipt("")
            tryVerify(()=>bar.minimized && restore.visible)
            compare(bar.width,bar.height)
            compare(station.mapToItem(field,0,0),initial)
            mouseClick(restore)
            tryVerify(()=>!bar.minimized && toggle.visible)
            mouseMove(bar,20,12)
            tryCompare(timer,"running",false)
            mouseClick(toggle)
            mouseMove(field,5,5)
            tryVerify(()=>bar.expanded && !timer.running)
            mouseClick(toggle)
            mouseMove(field,5,5)
            tryVerify(()=>bar.minimized)
            compare(field.workflow.parameter("L","speed","170",true),"")
            verify(bar.pending && !bar.minimized && !restore.visible)
            sent[2].receipt("超时")
            sent[3].receipt("")
            verify(!timer.running && bar.failed && bar.visible)
            compare(station.mapToItem(field,0,0),initial)
        } finally {win.close();win.destroy();wait(20)}
    }
    function test_monitor_receipt_shields_commands(){
        const win=windowType.createObject(null,{width:760})
        try {
            const field=findChild(win.contentItem,"field"), bar=findChild(field,"fieldOutcomeBar")
            const stop=findChild(field,"fieldStation_A_stop")
            win.requestActivate()
            waitForRendering(field)
            verify(stop.enabled && stop.visible)
            win.height=Math.round(stop.mapToItem(field,0,stop.height/2).y+bar.height/2+14)
            compare(field.workflow.parameter("L","speed","160",true),"")
            sent[0].receipt("超时")
            sent[1].receipt("")
            tryVerify(()=>bar.contains(stop.mapToItem(bar,stop.width/2,stop.height/2)))
            mouseClick(stop)
            compare(sent.length,2)
            mouseClick(findChild(bar,"fieldOutcomeDismiss"))
            verify(!bar.visible)
            mouseClick(stop)
            compare(sent.length,3)
            compare(sent[2].key,"Ab")
        } finally {win.close();win.destroy();wait(20)}
    }
    function test_boolean_parameter(){
        flow.rows=flow.rows.map(r=>r.key.endsWith("p")?Object.assign({},r,{kind:"Bool"}):r)
        const win=windowType.createObject(null)
        try {
            const choice=findChild(win.contentItem,"fieldParamBool_L_speed")
            const send=findChild(win.contentItem,"fieldSendParam_L_speed")
            win.requestActivate();waitForRendering(send);tryVerify(()=>choice.visible && !send.enabled)
            verify(choice.width>=100 && choice.width<=160)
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
    function test_line_parameter_receipts_and_station_readings() {
        const line=clone(flow.lines[0])
        line.params[0].unit="rpm"
        line.kpis=line.stations.map(s=>({id:s.id,source:"variable",deviceId:s.deviceId,
            name:"转速",unit:"rpm",variableKey:s.paramBindings.speed}))
        line.stations.push({id:"C",name:"无此参数",deviceId:"C",bindings:{},paramBindings:{},rules:[]})
        flow.lines=[line]
        const win=windowType.createObject(null)
        try {
            win.requestActivate()
            const field=findChild(win.contentItem,"field"), key="L_speed"
            const input=findChild(field,"fieldParamInput_"+key),send=findChild(field,"fieldSendParam_"+key)
            const a=findChild(findChild(field,"fieldStation_A"),"fieldKpi_A")
            const b=findChild(findChild(field,"fieldStation_B"),"fieldKpi_B")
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
            compare(a.text,"0");compare(b.text,"0")
            sample("Ap","42");tryCompare(a,"text","42");compare(b.text,"0")
            sample("Bp","42");tryCompare(b,"text","42")
            compare(findChild(field,"fieldParamReadback_"+key),null)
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
