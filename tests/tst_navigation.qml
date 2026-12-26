import QtQuick
import QtTest
import Workbench.Shell

TestCase {
    name:"StudioNavigation"
    when:windowShown
    WorkbenchSession {id:session;runtime:null;projectStore:null;transientPreview:true}
    Main {id:field;workspace:session;transientPreview:true;accessGate:isolatedAccounts;width:1140;height:740;systemAnimationsEnabled:false}
    readonly property var ui:field.studioWindow

    function initTestCase() {
        session.applyDocument({
            devices:[{id:"one",name:"一号线",protocol:"modbus-tcp",endpoint:"localhost:2502"},
                     {id:"two",name:"二号线",protocol:"modbus-tcp",endpoint:"localhost:2503"}],
            variables:[{deviceId:"one",name:"速度",key:"v1",address:"40001",kind:"Int16",access:"RO"},
                       {deviceId:"two",name:"温度",key:"v2",address:"40002",kind:"Float",access:"RW"},
                       {deviceId:"two",name:"速度",key:"v3",address:"40003",kind:"Int16",access:"RO"}],
            lines:[{id:"L1",name:"产线一",stations:[]},{id:"L2",name:"产线二",
                stations:[{id:"S2",name:"二号机",deviceId:"two",bindings:{},rules:[]}],
                kpis:[{id:"speed",source:"variable",deviceId:"two",name:"速度",variableKey:"v3"}]}],templates:[]})
        field.openStudio()
        tryVerify(()=>ui && ui.visible)
        ui.width=1200;ui.height=720
        verify(ui.prepare())
        ui.disk.listen(true)
        wait(150)
    }
    function cleanupTestCase(){if(ui){ui.engine.shutdown();ui.close()}}
    function test_00_quiet_badges(){
        const mes=findChild(field.contentItem,"navigation_mes")
        const log=findChild(field.contentItem,"navigation_log")
        session.logs.clear()
        compare(mes.count,"")
        compare(log.count,"")
        session.logs.record("测试","INF","通讯")
        compare(log.count,"")
        session.logs.record("测试告警","WRN","通讯")
        compare(log.count,"1")
        session.workflow.raiseExtensionAlarm("Test",{lineId:"L2",stationId:"S2",name:"测试报警",severity:"WRN"})
        compare(mes.count,"1")
        session.workflow.clearExtensionAlarms("Test","解除")
        session.logs.clear()
        compare(mes.count,"")
        compare(log.count,"")
        compare(field.countFor("devices"),"0/2")
    }
    function test_05_read_older_output_without_jumping() {
        const output=findChild(ui.contentItem,"studioOutput")
        const follow=findChild(ui.contentItem,"followStudioOutput")
        for(let i=0;i<50;++i)ui.log("测试","第 "+i+" 条")
        tryVerify(()=>output.contentHeight>output.height && output.atYEnd)
        waitForRendering(output)
        mouseWheel(output,output.width/2,output.height/2,0,120)
        tryVerify(()=>!ui.followOutput && !output.atYEnd && !output.moving)
        output.positionViewAtBeginning()
        const start=output.contentY
        ui.log("测试","新消息")
        wait(40)
        compare(output.contentY,start)
        follow.clicked()
        tryVerify(()=>output.atYEnd)
    }
    function test_04_monitor_locates_exact_variable_and_returns(){
        const item=name=>findChild(field.contentItem,name)
        field.showPage("mes")
        item("fieldLineTab_L2").clicked()
        tryVerify(()=>item("fieldInspect_speed")?.visible)
        const vars=item("variablesView")
        vars.filterMode="error"
        item("variableSearch").text="温度"
        field.inspectStationVariable("two","v1")
        compare(field.section,"mes")
        const metric=item("fieldInspect_speed")
        waitForRendering(metric)
        mouseClick(metric)
        tryCompare(field,"section","variables")
        compare(field.selectedDevice,1)
        compare(vars.currentKey,"v3")
        compare(vars.filterMode,"all")
        compare(item("variableSearch").text,"")
        item("returnToCaller").clicked()
        compare(field.section,"mes")
        verify(item("fieldPanel_L2").visible)
    }
    function test_03_monitor_configures_selected_line(){
        const item=name=>findChild(field.contentItem,name)
        field.showPage("mes")
        tryVerify(()=>item("fieldLineTab_L2")?.visible)
        item("fieldLineTab_L2").clicked()
        tryVerify(()=>item("fieldPanel_L2")?.visible)
        verify(!item("fieldConfigureParams_L2"))
        item("fieldConfigureLine").clicked()
        compare(field.section,"lines")
        tryCompare(item("lineName"),"text","产线二")
        tryCompare(item("lineParamAdd"),"visible",true)
    }
    function ask(data){return JSON.parse(testDisk.ask(ui.disk.root(),JSON.stringify(data)))}
    function test_02_monitor(){
        const result=ask({op:"monitorEvents",topic:"扫码完成"})
        compare(Object.keys(result),["ok"])
        verify(result.ok)
        tryVerify(()=>ui.monitor?.visible===true)
        compare(ui.monitor.topic,"扫码完成")
        verify(ask({op:"monitorEvents"}).ok)
        compare(ui.monitor.topic,"")
        ui.monitor.close()
    }
    function test_01_binding() {
        compare(ask({op:"list"}).projects.length,3)
        verify(ask({op:"locate",device:"two",key:"v1"}).error)
        verify(ask({op:"start",id:"unknown"}).error)
        findChild(field.contentItem,"devSearch").text="no-match"
        verify(ask({op:"locate",device:"two"}).ok)
        compare(field.section,"devices")
        tryVerify(()=>findChild(field.contentItem,"devCard1")?.located===true)
        verify(ask({op:"locate",device:"two",key:"v3"}).ok)
        compare(field.section,"variables")
        compare(field.selectedDevice,1)
        compare(findChild(field.contentItem,"variablesView").currentKey,"v3")
        compare(field.returnContextLabel,"")
    }
}
