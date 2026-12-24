import QtQuick
import QtTest
import Workbench.Shell
import "../qml/Workbench/Studio"

TestCase {
    name:"StudioDiscovery"
    when:windowShown
    WorkbenchSession {id:session;transientPreview:true;projectStore:null;runtime:null}
    Component {id:studio;StudioWindow {workspace:session;persistent:false;visible:true}}
    property var ui
    property string root
    function ids(){return ui.projects.map(p=>p.id)}
    function folders(){return JSON.parse(testDisk.read(root+"/Workbench.code-workspace")).folders.map(f=>f.path)}
    function init(){
        ui=createTemporaryObject(studio,this)
        verify(ui && ui.prepare())
        root=ui.disk.root()
        compare(ids(),["Collector","Traceability","MesReporter"])
    }
    function replaceDirectory(){
        verify(testDisk.rename(root,root+".old"))
        compare(ui.disk.initializeSources(["WidthControl"],[ui.disk.exampleSources("WidthControl")]),"")
        verify(testDisk.write(root+"/WidthControl/WidthControl/Axis.cs","// custom axis"))
    }
    function checkWidth(){
        compare(ids(),["WidthControl"])
        compare(ui.info(0).name,"整线调宽")
        compare(ui.info(0).approved,"")
        compare(ui.engine.status("WidthControl"),"待加载")
        compare(folders(),["WidthControl/WidthControl"])
        const index=testDisk.read(root+"/Workbench.g.slnx")
        verify(index.includes("WidthControl/WidthControl/WidthControl.csproj"))
        verify(!index.includes("Collector"))
        compare(testDisk.read(root+"/WidthControl/WidthControl/Axis.cs"),"// custom axis")
        compare(testDisk.read(root+"/Collector/Collector.sln"),"")
    }
    function test_visible_replacement(){
        replaceDirectory()
        tryVerify(()=>ids().length===1 && ui.workspaceReady)
        checkWidth()
        // Keep discovering later copies under the replacement directory.
        compare(ui.disk.create("Inspect",[{path:"Custom.cs",source:"// custom"}]),"")
        tryVerify(()=>ids().length===2)
        compare(ids(),["WidthControl","Inspect"])
        compare(folders(),["WidthControl/WidthControl","Inspect/Inspect"])
    }
    function test_immediate_open(){
        verify(testDisk.useCodeStub())
        const workspace=root+"/Workbench.code-workspace"
        const previous=JSON.parse(testDisk.read(workspace))
        previous.settings["dotnet.defaultSolution"]="Collector/Collector.sln"
        previous.settings["files.exclude"]["**/*.bak"]=true
        replaceDirectory()
        verify(testDisk.write(workspace,JSON.stringify(previous)))
        verify(testDisk.write(root+"/Workbench.g.slnx","<Solution/>"))
        findChild(ui.contentItem,"openCodeWorkspace").clicked()
        compare(ui.codeAction,"prepare")
        tryVerify(()=>testDisk.read(workspace+".opened")==="open\n")
        checkWidth()
        const settings=JSON.parse(testDisk.read(workspace)).settings
        compare(settings["dotnet.defaultSolution"],"../../Workbench.g.slnx")
        compare(settings["files.exclude"]["**/*.bak"],true)
    }
    function test_restore_before_startup(){
        ui.hide()
        replaceDirectory()
        const prior={custom:[],widthExample:false,metadata:{Collector:{name:"原任务",approved:"old"}},
                     plans:{Collector:"old"},deployments:{Collector:{version:"old"}}}
        ui.restoreWorkspace(prior)
        compare(ids(),["WidthControl"])
        compare(Object.keys(ui.engine.plans),[])
        compare(Object.keys(ui.engine.deployments),[])
        verify(ui.prepare())
        checkWidth()
        // First open on another computer, with no Studio settings.
        ui.restoreWorkspace(null)
        verify(ui.prepare())
        checkWidth()
    }
    function test_partial_and_empty(){
        const path=root+"/Collector/Collector/Collector.csproj"
        ui.updateInfo(1,Object.assign({},ui.info(1),{name:"扫码工位"}))
        verify(testDisk.rename(path,path+".copying"))
        const refresh=findChild(ui.contentItem,"refreshProjects")
        refresh.clicked()
        compare(ids(),["Traceability","MesReporter"])
        compare(ui.info(0).name,"扫码工位")
        verify(testDisk.rename(path+".copying",path))
        tryVerify(()=>ids().length===3)
        compare(ids(),["Traceability","MesReporter","Collector"])
        verify(testDisk.rename(root,root+".old"))
        refresh.clicked()
        compare(ids(),[])
        verify(!ui.workspaceReady)
        verify(ui.addDraft("OnlyOne"))
        compare(ids(),["OnlyOne"])
        compare(folders(),["OnlyOne/OnlyOne"])
    }
    function test_active_project(){
        ui.engine.workers.set("Collector",{id:"Collector"})
        replaceDirectory()
        verify(!ui.prepare())
        compare(ids()[0],"Collector")
        verify(ui.engine.workers.has("Collector"))
        ui.engine.workers.delete("Collector")
        tryVerify(()=>ids().length===1 && ui.workspaceReady)
        checkWidth()
    }
}
