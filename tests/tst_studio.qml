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
    Timer {id:heartbeat;interval:16;repeat:true;property int ticks:0;onTriggered:++ticks}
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
        compare(folders.map(f=>f.path),ui.projects.map(p=>p.id+"/"+p.id))
        const generated=testDisk.read(base+"/Collector/Workbench.g.cs")
        verify(generated.includes("Variable<short> @速度"))
        verify(generated.includes("Variable<float> @温度"))
        verify(generated.includes("/// <summary>设备「一号线」 · modbus-tcp · 1 个变量</summary>"))
        verify(generated.includes("一号线 / 速度 · 地址 40001 · Int16（short） · 只读 · 单位 mm/s · 低速 &lt; 5 &amp; 高速 &gt; 10"))
        verify(generated.includes("工程「扫码追溯」 · 订阅「扫码完成」，写入测试 PLC 并回读核对"))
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
    function test_01_workspace_filters(){
        const path=ui.disk.root()+"/Workbench.code-workspace"
        const read=()=>JSON.parse(testDisk.read(path))
        const config=read()
        const defaults=config.settings["files.exclude"]
        for(const pattern of ["**/bin","**/obj","*.sln","**/Workbench.SDK.dll","**/Workbench.SDK.xml","**/Workbench.g.cs"])
            compare(defaults[pattern],true)
        compare(defaults["**/*.cs"],undefined)
        compare(defaults["**/*.csproj"],true)
        compare(defaults["**/Workbench.g.targets"],true)
        verify(testDisk.read(ui.disk.root()+"/Collector/Workbench.g.targets").includes("Workbench.lastbuild"))
        compare(config.folders[0].path,"Collector/Collector")
        const index=ui.disk.root()+"/Workbench.g.slnx"
        const xml=testDisk.read(index)
        compare(config.settings["dotnet.defaultSolution"],"../../Workbench.g.slnx")
        compare(xml.split("<Project ").length-1,ui.projects.length)
        for(const p of ui.projects)
            verify(xml.includes('Path="'+p.id+'/'+p.id+'/'+p.id+'.csproj"'))
        verify(testDisk.write(index,""))
        verify(ui.prepare())
        compare(testDisk.read(index),xml)
        verify(testDisk.read(ui.disk.root()+"/"+config.folders[0].path+"/Collector.csproj").includes("../Workbench.SDK.dll"))
        verify(testDisk.read(ui.disk.root()+"/Collector/Collector.sln").includes("Collector.csproj"))

        // Existing workspaces can contain C# extension settings and custom file filters.
        config.settings["dotnet.defaultSolution"]="Collector/Collector.sln"
        config.settings["files.exclude"]={"**/bin":true,"**/obj":true,"**/Workbench.g.cs":false,"**/*.bak":true,"**/*.csproj":false}
        config.extensions.recommendations.push("example.keep")
        verify(testDisk.write(path,JSON.stringify(config)))
        verify(ui.prepare())
        const refreshed=read()
        compare(refreshed.settings["dotnet.defaultSolution"],"Collector/Collector.sln")
        compare(refreshed.settings["files.exclude"]["**/Workbench.g.cs"],false)
        compare(refreshed.folders[0].path,"Collector")
        compare(refreshed.settings["files.exclude"]["**/*.csproj"],false)
        compare(refreshed.settings["files.exclude"]["**/*.bak"],true)
        compare(refreshed.settings["files.exclude"]["*.sln"],true)
        compare(refreshed.settings["files.exclude"]["**/Workbench.SDK.dll"],true)
        compare(refreshed.settings["files.exclude"]["**/Workbench.SDK.xml"],true)
        compare(refreshed.settings["files.readonlyInclude"]["**/Workbench.g.cs"],true)
        verify(refreshed.extensions.recommendations.includes("example.keep"))
        const text=testDisk.read(path)
        verify(ui.prepare())
        compare(testDisk.read(path),text)
        refreshed.settings["files.exclude"]["**/Workbench.g.cs"]=true
        verify(testDisk.write(path,JSON.stringify(refreshed)))
        verify(ui.prepare())
        compare(read().folders[0].path,"Collector/Collector")
        compare(read().settings["files.exclude"]["**/*.csproj"],false)
        compare(read().settings["dotnet.defaultSolution"],"../../Workbench.g.slnx")
        const custom=read()
        custom.settings["dotnet.defaultSolution"]="../../Custom.slnx"
        verify(testDisk.write(path,JSON.stringify(custom)))
        verify(ui.prepare())
        compare(read().settings["dotnet.defaultSolution"],"../../Custom.slnx")
        delete custom.settings["dotnet.defaultSolution"]
        custom.settings["files.exclude"]["**/Workbench.g.cs"]=false
        verify(testDisk.write(path,JSON.stringify(custom)))
        verify(ui.prepare())
        compare(read().settings["dotnet.defaultSolution"],"../Workbench.g.slnx")
        custom.settings["files.exclude"]["**/Workbench.g.cs"]=true
        custom.settings["files.exclude"]["**/*.csproj"]=true
        verify(testDisk.write(path,JSON.stringify(custom)))
        verify(ui.prepare())
        compare(read().settings["dotnet.defaultSolution"],"../../Workbench.g.slnx")
    }
    function test_02_templates(){
        for(const p of Catalog.templates()){
            const source=testDisk.read(ui.disk.root()+"/"+p.id+"/"+p.id+"/"+p.id+".cs")
            verify(source.includes("class "+p.id+" : Extension"))
            verify(source.includes("OnInitialize"))
            verify(source.includes("继续"))
            verify(!source.includes("#define BARCODE_DEMO"))
        }
        compare(testDisk.read(ui.disk.root()+"/Collector/Collector/DemoDevices.cs"),"")
    }
    function test_03_new_project(){
        verify(!ui.addDraft("../invalid"))
        verify(!ui.addDraft("CON"))
        verify(ui.addDraft("Inspection"))
        verify(!ui.addDraft("inspection"))
        const path=ui.disk.root()+"/Inspection/Inspection/Main.cs"
        const source=testDisk.read(path)
        verify(source.includes(": Extension"))
        verify(source.includes("public override void OnInitialize()"))
        verify(source.includes("方法返回后工程继续运行"))
        verify(source.includes("public override void OnShutdown()"))
        verify(testDisk.read(ui.disk.root()+"/Inspection/Inspection/Inspection.csproj").includes("<RootNamespace>Workshop</RootNamespace>"))
        const docs=ui.disk.root()+"/Inspection/Workbench.SDK.xml"
        const xml=testDisk.read(docs)
        for(const name of ["OnInitialize","OnInitializeAsync","OnShutdown","OnShutdownAsync"])
            verify(xml.includes('M:Workbench.SDK.Extension.'+name+'"'),name)
        verify(xml.includes("方法返回后工程继续运行"))
        verify(!xml.includes("M:Workbench.SDK.Extension.OnStart"))
        verify(!xml.includes("M:Workbench.SDK.Extension.OnStop"))
        verify(testDisk.read(docs).includes("M:Workbench.SDK.RawChannel.StartAsync"))
        verify(testDisk.read(docs).includes("M:Workbench.SDK.Extension.OnSample"))
        verify(testDisk.read(docs).includes("M:Workbench.SDK.RawChannel.SendAsync"))
        verify(testDisk.write(docs,""))
        verify(testDisk.write(path,"// external edit"))
        verify(ui.prepare())
        verify(testDisk.read(docs).includes("打开自由协议通道"))
        compare(testDisk.read(path),"// external edit")
        const folders=JSON.parse(testDisk.read(ui.disk.root()+"/Workbench.code-workspace")).folders
        compare(folders.length,4)
        compare(folders[3].path,"Inspection/Inspection")
        verify(testDisk.read(ui.disk.root()+"/Workbench.g.slnx").includes('Path="Inspection/Inspection/Inspection.csproj"'))
    }
    function test_04_async_editor(){
        verify(testDisk.useCodeStub())
        const open=findChild(ui.contentItem,"openCodeWorkspace")
        const install=findChild(ui.contentItem,"installCodePlugin")
        const path=ui.disk.root()+"/Workbench.code-workspace"
        const last=()=>ui.outputModel.get(ui.outputModel.count-1)
        const count=ui.outputModel.count
        open.clicked()
        ui.openCode()
        ui.openCode(true)
        compare(ui.codeAction,"open")
        verify(!open.enabled && !install.enabled)
        compare(ui.outputModel.count,count+1)
        tryCompare(ui,"codeAction","")
        compare(last().tag,"VS Code",last().body)
        tryVerify(()=>testDisk.read(path+".opened")==="open\n")

        ui.updateInfo(0,Object.assign({},ui.info(0),{purpose:"更新后打开"}))
        open.clicked()
        compare(ui.codeAction,"prepare")
        tryCompare(ui,"codeAction","")
        verify(testDisk.read(ui.disk.root()+"/Collector/Workbench.g.cs").includes("更新后打开"))
        tryVerify(()=>testDisk.read(path+".opened")==="open\nopen\n")

        heartbeat.start()
        install.clicked()
        tryVerify(()=>ui.codeAction==="install" && heartbeat.ticks>=4)
        heartbeat.stop()
        tryCompare(ui,"codeAction","")
        verify(last().body.includes("插件已安装"),last().body)

        const original=testDisk.read(path)
        verify(testDisk.write(path,"broken"))
        open.clicked()
        tryCompare(ui,"codeAction","")
        compare(last().tag,"错误")
        compare(testDisk.read(path),"broken")
        verify(open.enabled && install.enabled)
        verify(testDisk.write(path,original))
    }
}
