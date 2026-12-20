import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

import "../qml/Workbench/Studio/StudioCatalog.js" as Catalog
TestCase {
    name: "ExtensionStudio"
    when: windowShown
    WorkbenchSession {
        id: session
        transientPreview: true
        projectStore: null
        runtime: null
    }
    StudioWindow { id: ui; workspace: session; persistent:false; visible: true; width: 1200; height: 740 }
    function init() {
        session.applyDocument({
            devices:[{id:"one",name:"一号线",protocol:"modbus-tcp",endpoint:"192.0.2.10:502"},
                     {id:"two",name:"回流焊",protocol:"modbus-tcp",endpoint:"192.0.2.11:502"}],
            variables:[{deviceId:"one",name:"速度",key:"v1",address:"40001",kind:"Int16",access:"RO",unit:"mm/s",note:"低速 < 5 & 高速 > 10"},
                       {deviceId:"two",name:"温度",key:"v2",address:"40002",kind:"Float",access:"RW"}],
            lines:[],templates:[]})
        verify(ui.prepare())
    }
    function test_01_catalog() {
        const base=ui.disk.root()
        const folders=JSON.parse(testDisk.read(base+"/Workbench.code-workspace")).folders
        compare(folders.length,3)
        const generated=testDisk.read(base+"/Collector/Workbench.g.cs")
        verify(generated.includes("Variable<short> @速度"))
        verify(generated.includes("Variable<float> @温度"))
        verify(generated.includes("/// <summary>设备「一号线」 · modbus-tcp · 1 个变量</summary>"))
        verify(generated.includes("一号线 / 速度 · 地址 40001 · Int16（short） · 只读 · 单位 mm/s · 低速 &lt; 5 &amp; 高速 &gt; 10"))
        verify(generated.includes("工程「扫码追溯」 · 订阅扫码完成事件，记录条码"))
        verify(!generated.includes("192.0.2"))
        verify(!testDisk.read(base+"/devices.json").includes("192.0.2"))
    }
    function test_01_note_refresh(){
        const hash=ui.engine.binding()
        const rows=session.variables.exportConfig()
        rows[0].note="传送带\n</summary>\u2028public class Injected {}"
        session.variables.loadConfig(rows)
        compare(ui.engine.binding(),hash)
        tryVerify(()=>testDisk.read(ui.disk.root()+"/Collector/Workbench.g.cs")
                  .includes("传送带 &lt;/summary&gt; public class Injected {}</summary>"))
        ui.updateInfo(0,Object.assign({},ui.info(0),{purpose:"入料 & 出料"}))
        tryVerify(()=>testDisk.read(ui.disk.root()+"/Traceability/Workbench.g.cs").includes("入料 &amp; 出料"))
    }
    function test_01_device_refresh(){
        const devices=session.devicesData.slice()
        const added={id:"new",name:"232",protocol:"modbus-tcp",endpoint:"192.0.2.12:502",autoConnect:false}
        function verifyBindings(hasNewDevice) {
            for(const project of ui.projects){
                const path=ui.disk.root()+"/"+project.id+"/Workbench.g.cs"
                tryVerify(()=>testDisk.read(path).includes("public static Route2 @_232")===hasNewDevice)
                const text=testDisk.read(path)
                compare(text.includes("/// <summary>设备「232」 · modbus-tcp · 0 个变量</summary>"),hasNewDevice)
                verify(text.includes("/// <summary>设备「一号线」"))
                verify(text.includes("/// <summary>一号线 / 速度 · 地址 40001"))
                verify(text.includes("低速 &lt; 5 &amp; 高速 &gt; 10"))
                verify(text.includes("/// <summary>工程「扫码追溯」"))
            }
        }
        // Exercise the automatic refresh from device management, without calling prepare().
        compare(session.updateDevices(devices.concat([added])),"")
        verifyBindings(true)
        compare(session.updateDevices(devices),"")
        verifyBindings(false)
    }
    function test_02_templates(){
        for(const p of Catalog.templates())verify(p.source.includes("class "+p.id+" : Extension"))
    }
    function test_03_new_project(){
        verify(!ui.addDraft("../invalid"))
        verify(!ui.addDraft("CON"))
        verify(ui.addDraft("Inspection"))
        verify(!ui.addDraft("inspection"))
        const path=ui.disk.root()+"/Inspection/Inspection/Main.cs"
        verify(testDisk.read(path).includes(": Extension"))
        verify(testDisk.read(ui.disk.root()+"/Inspection/Inspection/Inspection.csproj").includes("<RootNamespace>Workshop</RootNamespace>"))
        const docs=ui.disk.root()+"/Inspection/Workbench.SDK.xml"
        verify(testDisk.read(docs).includes("M:Workbench.SDK.RawChannel.StartAsync"))
        verify(testDisk.read(docs).includes("M:Workbench.SDK.Extension.OnSample"))
        verify(testDisk.read(docs).includes("M:Workbench.SDK.RawChannel.SendWithResultAsync"))
        verify(testDisk.write(docs,""))
        verify(testDisk.write(path,"// external edit"))
        verify(ui.prepare())
        verify(testDisk.read(docs).includes("打开自由协议通道"))
        compare(testDisk.read(path),"// external edit")
        compare(JSON.parse(testDisk.read(ui.disk.root()+"/Workbench.code-workspace")).folders.length,4)
    }
}
