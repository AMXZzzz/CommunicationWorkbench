import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

TestCase {
    name:"EventMonitor"
    when:windowShown
    WorkbenchSession {id:workspace;runtime:null;projectStore:null;transientPreview:true}
    StudioWindow {id:ui;workspace:workspace;visible:true;persistent:false;width:750;height:480}
    readonly property var history:ui.engine.history
    readonly property var panel:ui.monitor
    function publish(value='"PCB-000001"',type="System.String",topic="扫码完成",targets=["Collector","Traceability"]){
        const seq=history.capture("Collector",{topic,valueType:type,payload:value},targets)
        history.report("Collector",{trace:seq,slot:0,count:0,state:"none"})
        return seq
    }
    function report(trace,state,slot=1,count=1,detail=""){
        history.report("Traceability",{trace,state,slot,count,method:"OnBarcode",ms:12.34,detail})
    }
    function rows(topic="",project="",kind="",text=""){return history.snapshot(topic,project,kind,text).rows}
    function control(id){return findChild(panel.contentItem,id)}
    function cleanup(){ui.resetMonitor()}
    function cleanupTestCase(){ui.engine.shutdown();ui.close()}
    function test_01_receipts(){
        const seq=publish()
        compare(rows()[0].state,"等待回执")
        history.report("Other",{trace:seq,state:"none",slot:0,count:0})
        compare(rows("","Traceability").length,0)
        report(seq,"running",1,2)
        report(seq,"queued",1,2)
        compare(rows()[0].state,"执行中")
        report(seq,"returned",1,2)
        report(seq,"running",1,2)
        compare(rows()[0].state,"等待回执")
        report(seq,"failed",2,2,"条码过长")
        const d=history.detail(seq)
        compare(d.deliveries.map(r=>r.code),["returned","failed"])
        compare(d.receivers,["Traceability"])
        compare(rows("扫码完成","Traceability","issue","ONbarcode").length,1)
        compare(rows("","Collector","issue","过长").length,1)
        compare(rows("","Other").length,0)
        const missing=publish()
        history.release("Traceability")
        report(missing,"returned")
        compare(history.detail(missing).state,"已中断")
        compare(history.detail(seq).state,"回调异常")
    }
    function test_02_payload(){
        const json='{"name":"\\u626B\\u7801\\n\\"","n":9223372036854775807,"d":1.234567890123456789}'
        const seq=publish(json,"Part","检测结果")
        compare(history.detail(seq).raw,json)
        compare(history.detail(seq).value,'{"name": "扫码\\n\\"", "n": 9223372036854775807, "d": 1.234567890123456789}')
        compare(rows("检测结果","","","扫码").length,1)
        compare(history.detail(publish('"AAH/DA=="',"System.Byte[]")).value,"00 01 FF 0C")
        compare(history.detail(publish("null")).value,"null")
        compare(history.detail(publish("false","System.Boolean")).value,"false")
        compare(history.detail(publish("0","System.Int32")).value,"0")
        compare(history.detail(publish('"\\u4E2D\\u6587"')).value,"中文")
        const big=history.detail(publish(JSON.stringify("x".repeat(145000))))
        verify(big.truncated)
        compare(big.bytes,145002)
        compare(big.raw.length,131072)
    }
    function test_03_freeze_and_limits(){
        const first=publish()
        report(first,"queued")
        history.pause(true)
        report(first,"returned")
        compare(rows()[0].state,"排队中")
        for(let i=0;i<505;++i)publish(String(i),"System.Int32","计数",["Collector"])
        compare(rows().length,1)
        history.pause(false)
        const view=history.snapshot("","","","")
        compare(view.rows.length,500)
        compare(view.evicted,6)
        compare(view.unhandled,500)
        compare(view.rows[0].preview,"504")
        verify(!history.detail(first).seq)
        history.pause(true)
        history.clear()
        const next=publish()
        verify(next>first)
        report(first,"returned")
        compare(rows().length,0)
        history.pause(false)
        compare(rows().length,1)
        compare(rows()[0].kind,"pending")
        for(let j=0;j<24;++j)publish(JSON.stringify("z".repeat(130000)))
        verify(history.snapshot("","","","").evicted>0)
    }
    function test_04_window(){
        const older=publish('"PCB-000001"')
        report(older,"returned")
        const noSub=publish('"PCB-000002"',"System.String","扫码完成",["Collector"])
        const recent=publish('"\\u6761\\u7801-03"')
        report(recent,"failed",1,1,"模拟回调异常")
        mouseClick(findChild(ui.contentItem,"monitorEvents"))
        tryVerify(()=>panel?.visible===true)
        const list=control("eventRows")
        tryCompare(list,"count",3)
        compare(panel.chosen.seq,recent)
        compare(control("eventPayload").text,"条码-03")
        verify(control("eventCallbacks").text.includes("模拟回调异常"))
        mouseClick(control("eventJson"))
        compare(control("eventPayload").text,'"\\u6761\\u7801-03"')
        mouseClick(control("eventValue"))
        mouseClick(control("pauseEvents"))
        report(publish('"PCB-000004"'),"returned")
        compare(panel.stats.total,3)
        tryVerify(()=>!!list.itemAtIndex(2))
        mouseClick(list.itemAtIndex(2))
        compare(panel.selected,older)
        mouseClick(control("pauseEvents"))
        compare(panel.chosen.seq,older)
        compare(panel.stats.total,4)
        const filter=control("eventSearch")
        filter.text="pcb-000002";filter.textEdited()
        tryCompare(list,"count",1)
        compare(panel.chosen.seq,noSub)
        panel.width=790;panel.height=535
        ui.openEventMonitor("扫码完成")
        compare(list.count,4)
        compare(control("topicFilter").currentText,"扫码完成")
        const status=control("statusFilter")
        status.currentIndex=3;status.activated(3)
        compare(list.count,1)
        compare(panel.chosen.seq,recent)
        const project=control("projectFilter")
        project.activated(panel.projects.indexOf("Traceability")+1)
        compare(list.count,1)
        mouseClick(control("clearEvents"))
        compare(list.count,0)
        compare(control("eventPayload").text,"")
        publish()
        ui.access={user:"another",canConfigure:true}
        tryVerify(()=>!panel)
        compare(rows().length,0)
    }
    function test_05_operator(){
        ui.persistent=true
        ui.access={user:"engineer",canConfigure:true}
        ui.openEventMonitor()
        verify(panel.visible)
        let packet
        const worker={id:"Collector",process:{send:p=>packet=p}}
        const event={op:"event",topic:"扫码完成",payload:'"A"',valueType:"System.String"}
        ui.engine.workers.set(worker.id,worker)
        try{
            ui.engine.receive(worker,event)
            verify(packet.trace>0)
            compare(rows().length,1)
            ui.access={user:"operator",canConfigure:false}
            tryVerify(()=>!ui.monitor)
            ui.openEventMonitor()
            verify(!ui.monitor)
            ui.engine.receive(worker,Object.assign({},event,{trace:2025}))
            compare(packet.trace,0)
            compare(packet.payload,'"A"')
            compare(rows().length,0)
        }finally{
            ui.engine.workers.delete(worker.id)
            ui.persistent=false
        }
    }
}
