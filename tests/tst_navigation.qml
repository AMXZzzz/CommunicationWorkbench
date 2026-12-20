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
            lines:[],templates:[]})
        field.openStudio()
        tryVerify(()=>ui && ui.visible)
        ui.width=1200;ui.height=720
        verify(ui.prepare())
        ui.disk.listen(true)
        wait(150)
    }
    function cleanupTestCase(){if(ui){ui.engine.shutdown();ui.close()}}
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
