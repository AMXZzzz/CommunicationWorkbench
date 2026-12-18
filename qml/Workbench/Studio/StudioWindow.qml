pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import QtQuick.Dialogs as Dialogs
import Workbench.Editor
import Workbench.Primitives
import "StudioCatalog.js" as Catalog
import "Bindings.js" as Code

ApplicationWindow {
    id: win
    objectName: "extensionStudio"
    required property var workspace
    signal locateBinding(string deviceId,string pointKey)
    readonly property alias navigation: navigationController
    StudioNavigation {id:navigationController;studio:win;anchors.fill:parent}
    function paneFor(key) {
        const index=book.tabIndex(key)
        return index>=0 ? pages.itemAt(index) : null
    }
    property var access:null
    readonly property bool editing:!persistent || !!access?.canConfigure || workspace.transientPreview
    property var metadata:({})
    function info(index) {
        const p=projects[index]
        const purpose=["读取在线设备的变量缓存","订阅扫码完成事件，记录条码","查看扫码追溯工程信息，不自动上传数据"]
        return metadata[p.id] || {name:p.name,purpose:purpose[index]||"",author:"",version:"",approved:""}
    }
    function updateInfo(index,details) {
        if(!editing)return
        const copy=Object.assign({},metadata)
        copy[projects[index].id]=details
        metadata=copy
        save(true)
        workspace.journal.record(engine.source(projects[index].id),"授权",details.approved?"授权现场启停":"仅开发者可启停")
    }
    function editInfo(index){if(editing)properties.edit(index)}
    TaskProperties {id:properties;studio:win}
    property bool persistent: !workspace.transientPreview
    transientParent: null
    minimumWidth: 760
    minimumHeight: 490
    width: Math.max(minimumWidth,Math.min(1550,Screen.desktopAvailableWidth-40))
    height: Math.max(minimumHeight,Math.min(940,Screen.desktopAvailableHeight-74))
    title: "扩展开发  ·  " + projectName + "  —  通讯调试工具"
    color: "#1e1f23"
    font.family: "Microsoft YaHei UI"
    palette.window: "#202228"
    palette.windowText: "#d7dce5"
    palette.base: "#191b1f"
    palette.button: "#2c3038"
    palette.buttonText: "#d7dce5"
    palette.text: "#d7dce5"
    palette.highlight: "#145e9b"
    palette.highlightedText: "white"
    readonly property string path: workspace.projectStore?.filePath || ""
    readonly property string projectName: path.split(/[\\/]/).pop().replace(/\.json$/i,"") || "现场工程"
    readonly property var devices: Catalog.entries(workspace.devicesData,true)
    readonly property var points: pointsFor(deviceIndex)
    property string deviceKey: ""
    property string pointKey: ""
    readonly property int deviceIndex: devices.length ? Math.max(0,devices.findIndex(d=>d.row.id===deviceKey)) : -1
    readonly property int pointIndex: points.length ? Math.max(0,points.findIndex(p=>p.row.key===pointKey)) : -1
    property var projects: Catalog.templates()
    readonly property ProjectFiles book: ProjectFiles {
        onActivated:key=>{

            win.codePane?.editor.forceActiveFocus()
        }
    }
    readonly property int current: book.project
    readonly property var dirty: book.dirty
    property int codeSize:16
    readonly property StudioRuntime engine: StudioRuntime {
        studio:win
        onPlansChangedByUser:win.save(true)
    }
    readonly property var enabledIds: projects.map(p=>p.id).filter(id=>["编译中","运行中","停止中"].includes(engine.status(id)))
    readonly property alias outputModel:messages
    property bool showExplorer: true
    property bool showOutput: true
    property bool showWatch: true
    property bool showHelp: false
    readonly property var codePane: {
        const count=pages.count
        const index=book.tabIndex(book.active)
        return index>=0 && index<count ? pages.itemAt(index) : null
    }
    Settings {
        id: storage
        location: StandardPaths.writableLocation(StandardPaths.AppLocalDataLocation) + "/studio-drafts.ini"
        category: Qt.md5(win.path)
    }
    function pointsFor(index) {
        return index<0 ? [] : Catalog.entries(workspace.variables.store.layout.byDevice.get(index) || [],false)
    }
    function toggleWatch() {
        if (panes.width < 880 && showExplorer) {
            showExplorer = false
            showWatch = true
        } else showWatch = !showWatch
    }
    function selectDevice(index) {
        if (!devices[index]) return
        deviceKey = devices[index].row.id
        pointKey = ""
    }
    function insertPoint(index) {
        if (!points[index] || !codePane) return
        codePane.insertExpression("Devices." + devices[deviceIndex].name + "." + points[index].name)
    }
    function save(quiet=false) {
        if (!persistent || workspace.transientPreview || loadFailed) return
        const state={custom:projects.slice(3).map(p=>p.id),metadata,plans:engine.plans,documents:book.snapshot()}
        storage.setValue("workspaceV2",JSON.stringify(state))
        storage.setValue("runAtStartup",Object.keys(engine.plans).length>0)
        storage.setValue("hasDelegatedTasks",projects.some((p,i)=>!!info(i).approved))
        storage.sync()
        book.dirty=[]
        if (!quiet) log("草稿","已保存全部代码与工程设置至本机")
    }
    function openFile(index) {
        const file = book.nodes.find(n=>n.project===index && !n.folder)
        if (file) book.open(file.key)
        else newFile("p"+index)
    }
    function addDraft(id) {
        if (!/^[A-Za-z_][A-Za-z0-9_]{0,31}$/.test(id) || /^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$/i.test(id) || projects.some(p=>p.id.toLowerCase()===id.toLowerCase())) return false
        projects = projects.concat([{id, name:id}])
        const source="using Workbench.SDK;\n\nnamespace Workshop;\n\npublic sealed class "+id+" : Extension\n{\n    public override void OnStart()\n    {\n        Log.Info(\"工程已启动\");\n    }\n\n    public override void OnStop()\n    {\n        Log.Info(\"工程已停止\");\n    }\n}\n"
        const index=projects.length-1
        const key=book.appendProject(projects[index],index,source)
        book.open(key)
        book.mark(key)
        revealItem(key)
        log("草稿","已新建工程 "+id+".sln  ·  默认未启用")
        return true
    }
    function revealItem(key) {
        showExplorer=true
        explorer.reveal(key)
    }
    function newProject() { itemDialog.showFor("project") }
    function newFile(parentKey,folder=false) { itemDialog.showFor(folder?"folder":"file",parentKey) }
    function renameItem(node) { itemDialog.showFor("rename",node.parentKey,node) }
    function deleteItem(node) { itemDialog.showFor("delete",node.parentKey,node) }
    ProjectItemDialog {id:itemDialog;studio:win}
    Shortcut {sequence:"Ctrl+Shift+N";onActivated:win.newProject()}
    Shortcut {sequence:"Ctrl+N";onActivated:win.newFile(explorer.parentKey)}
    Shortcut {sequence:"Ctrl+W";onActivated:book.close(book.active)}
    function toggleProject(index) {
        const id=projects[index].id
        if (!editing || workspace.transientPreview || loadFailed) return
        const actor=access?.user?" · "+access.user:""
        if (engine.workers.has(id)) engine.stop(id,"开发者停用"+actor)
        else {
            showHelp=false
            showOutput=true
            save(true)
            engine.start(index,"","开发者启动"+actor)
        }
    }
    SolutionExporter { id: exporter }
    function exportProject(index,folder) {
        if(!editing)return {error:"需要工程师或管理员权限"}
        const entries=Code.files(win,index,Code.generate(Code.snapshot(win),projects))
        const result=exporter.write(folder,projects[index].id,entries)
        showOutput=true
        showHelp=false
        log("导出",result.error || result.solution)
        return result
    }
    function chooseDestination(index) {
        destination.index=index
        destination.open()
    }
    Dialogs.FolderDialog {
        id:destination
        property int index:0
        title:"选择导出位置，将新建 "+win.projects[index].id+" 目录"
        onAccepted:{
            const result=win.exportProject(index,selectedFolder)
            exportResult.detail=result.error || result.solution
            exportResult.failure=!!result.error
            exportResult.open()
        }
    }
    Dialog {
        id:exportResult
        property bool failure
        property string detail
        width:440;anchors.centerIn:parent;modal:true
        title:failure?"导出失败":"已导出 VS 解决方案"
        standardButtons:Dialog.Ok
        contentItem:Ink {text:exportResult.detail + (exportResult.failure?"":"\n\n已附带 SDK 和设备绑定。导出的是当前快照。")
            wrapMode:Text.Wrap;elide:Text.ElideNone}
    }
    ListModel {id: messages}
    function log(tag, text) {
        if (messages.count>=150) messages.remove(0)
        messages.append({stamp:Qt.formatTime(new Date(),"hh:mm:ss"),tag,body:text})
        Qt.callLater(output.positionViewAtEnd)
    }
    property bool loadFailed:false
    function restoreWorkspace(data) {
        if (data) {
            const custom=(data.custom || []).map(id=>({id,name:id}))
            const count=projects.length+custom.length
            if (!data.documents && (data.drafts?.length!==count || data.drafts.some(d=>typeof d!=="string")))
                throw Error("代码草稿无效")
            projects=projects.concat(custom)
            engine.plans=data.plans || {}
            metadata=data.metadata || {}
            if (data.documents) {
                if (!book.restore(data.documents,count)) throw Error("文件树无效")
                return
            }
        }
        projects.forEach((p,i)=>book.appendProject(p,i,data?data.drafts[i]:p.source))
        if (!data) {
            const folder=book.create("p0","Models",true)
            const sample=book.create(folder,"Sample.cs",false,
                "namespace Workshop.Models;\n\npublic record Sample(string Name, string Value, DateTime Timestamp);\n")
            const formatter=book.create("p0","SampleFormatter.cs",false,
                "using Workshop.Models;\n\nnamespace Workshop;\n\npublic static class SampleFormatter\n{\n    public static string Format(Sample point)\n        => $\"{point.Timestamp:HH:mm:ss}  {point.Name} = {point.Value}\";\n}\n")
            book.close(sample)
            book.close(formatter)
            book.dirty=[]
        }
        book.open("entry0")
    }
    Component.onCompleted: {
        try {
            const raw=!persistent ? "null" : storage.value("workspaceV2",storage.value("workspace","null"))
            restoreWorkspace(JSON.parse(raw))
        } catch(error) {
            loadFailed=true
            log("草稿","本机草稿读取失败，已停用保存以保留原文件。"+error)
        }
        log("工程",projectName+"  ·  "+devices.length+" 台设备，"+workspace.variables.configuredRows.length+" 个变量")
        log("编辑","Devices. 查看设备 · 右键或 F12 转到定义 · Alt+F12 速览 · Shift+F12 引用 · F2 重命名 · Alt+← 返回")
        log("提示","启用会编译并执行本机代码，可读写设备。只启用可信源码。修改代码后需停用再启用。")
        if (!loadFailed && !workspace.transientPreview && workspace.readableProject) {
            projects.forEach((p,i)=>{
                const hash=engine.plans[p.id]
                if (typeof hash==="string" && hash) engine.start(i,hash)
            })
        }
    }
    onClosing: {
        if (!workspace.transientPreview)save()
    }
    Shortcut {sequence:"Ctrl+S";onActivated:win.save()}
    Shortcut {sequence:"Ctrl+B";onActivated:win.showExplorer=!win.showExplorer}
    Shortcut {sequence:"Ctrl+J";onActivated:win.showOutput=!win.showOutput}
    Shortcut {sequence:"Ctrl+=";onActivated:win.codeSize=Math.min(24,win.codeSize+1)}
    Shortcut {sequence:"Ctrl+-";onActivated:win.codeSize=Math.max(12,win.codeSize-1)}

    component Divider: Rectangle {
        implicitWidth:1;implicitHeight:1;color:"#34363d"
    }
    component Handle: Rectangle {
        implicitWidth: 3; implicitHeight:3
        color: SplitHandle.pressed || SplitHandle.hovered ? "#348ce6" : "#2c2e34"
    }
    ColumnLayout {
        anchors.fill:parent
        spacing:0
        Rectangle {
            Layout.fillWidth:true; implicitHeight:43; color:"#191a1e"
            RowLayout {
                anchors.fill:parent;anchors.leftMargin:13;anchors.rightMargin:10;spacing:8
                Glyph {name:"terminal";color:"#73b6ff";size:20}
                Ink {text:"扩展开发";font.bold:true;font.pixelSize:14}
                Divider {Layout.preferredHeight:17;Layout.leftMargin:5;Layout.rightMargin:5}
                Tool {glyph:"file";text:"保存草稿";hint:"Ctrl+S";onClicked:win.save()}
                Tool {visible:!!win.access;glyph:"close";text:"返回现场";hint:"关闭工作区，任务继续运行。交班请退出登录";onClicked:win.close()}
                Ink {visible:win.width>=930;Layout.leftMargin:10;text:"运行中 "+win.engine.running().length+" / "+win.projects.length;color:"#a2b1c5";font.pixelSize:12}
                Item {Layout.fillWidth:true}
                Rectangle {
                    radius:4;color:"#352d21";border.color:"#59482d";implicitWidth:87;implicitHeight:23
                    Ink {anchors.centerIn:parent;text:"C# · Roslyn";font.pixelSize:12;color:"#f1c683"}
                }
                Divider {Layout.preferredHeight:17;Layout.leftMargin:5;Layout.rightMargin:5}
                Tool {glyph:"sidebar";hint:"资源管理器 · Ctrl+B";onClicked:win.showExplorer=!win.showExplorer}
                Tool {glyph:"terminal";hint:"输出 · Ctrl+J";onClicked:win.showOutput=!win.showOutput}
                Tool {glyph:"monitor";hint:"变量监视";onClicked:win.toggleWatch()}
            }
        }
        Divider {Layout.fillWidth:true}
        RowLayout {
            Layout.fillWidth:true;Layout.fillHeight:true;spacing:0
            Rectangle {
                color:"#18191d";implicitWidth:46;Layout.fillHeight:true
                Column {
                    anchors.horizontalCenter:parent.horizontalCenter;y:7;spacing:7
                    Repeater {
                        model:["folder","search","devices","monitor"]
                        delegate: Tool {
                            required property int index
                            required property string modelData
                            width:42;height:38;glyph:modelData;iconSize:21
                            hint:["解决方案","查找设备与变量","设备与变量","变量监视"][index]
                            tint:marker.visible?"#ffffff":"#a1a6b1"
                            Rectangle {id:marker;visible:parent.index===0 && win.showExplorer;height:parent.height;width:2;color:"#449ef9"}
                            onClicked:{
                                if(index===3) win.toggleWatch()
                                else {
                                    win.showExplorer=true

                                    explorer.navigate(index)
                                }
                            }
                        }
                    }
                }
                Tool {anchors.bottom:parent.bottom;anchors.bottomMargin:10;anchors.horizontalCenter:parent.horizontalCenter
                    glyph:"help";iconSize:20;hint:"快捷键";onClicked:{win.showHelp=true;win.showOutput=true}}
            }
            Divider {Layout.fillHeight:true}
            SplitView {
                id: panes
                Layout.fillWidth:true;Layout.fillHeight:true
                handle: Handle {}
                StudioExplorer {
                    id: explorer
                    studio: win
                    visible: win.showExplorer
                    SplitView.minimumWidth:180;SplitView.preferredWidth:Math.min(263,panes.width*0.205)
                    SplitView.maximumWidth:Math.max(180,panes.width*0.34)
                }
                SplitView {
                    orientation: Qt.Vertical
                    SplitView.fillWidth:true;SplitView.minimumWidth:335
                    handle: Handle {}
                    ColumnLayout {
                        SplitView.fillHeight:true;SplitView.minimumHeight:160
                        spacing:0
                        DocumentTabs {studio:win;Layout.fillWidth:true}
                        RowLayout {
                            Layout.fillWidth:true;Layout.leftMargin:15;Layout.rightMargin:8;Layout.preferredHeight:33;spacing:8
                            Glyph { name:"folder";size:15;color:"#e7bd79" }
                            Ink { text:win.projectName;color:"#b7bed0";font.pixelSize:12;Layout.maximumWidth:130 }
                            Glyph {name:"chevron";size:11;color:"#868d9d"}
                            Ink { Layout.fillWidth:true; text:book.file ? win.projects[win.current].id+".sln    ›    "+book.path(book.active).split(" / ").slice(1).join("    ›    ") : "未打开文件";color:"#b7bed0";font.pixelSize:12}
                            Tool {visible:!!win.codePane;text:"补全   Ctrl+Space";tint:"#94bfe9";onClicked:win.codePane?.suggest()}
                        }
                        Divider {Layout.fillWidth:true}
                        Item {
                            Layout.fillWidth:true;Layout.fillHeight:true
                            Repeater {
                                id:pages
                                model:book.tabs
                                delegate:CodePane {
                                    studio:win
                                    anchors.fill:parent
                                    visible:fileKey===book.active
                                    size:win.codeSize
                                }
                            }
                            Column {
                                anchors.centerIn:parent
                                visible:book.tabs.count===0
                                spacing:16
                                Ink {text:"从资源管理器打开文件，或新建代码文件";color:"#99a9bf"}
                                Tool {anchors.horizontalCenter:parent.horizontalCenter;text:"新建代码文件   Ctrl+N";primary:true;onClicked:win.newFile(explorer.parentKey)}
                            }
                        }
                    }
                    Rectangle {
                        visible:win.showOutput
                        SplitView.minimumHeight:90;SplitView.preferredHeight:Math.min(198,win.height*0.215)
                        color:"#1b1c20"
                        ColumnLayout {
                            anchors.fill:parent;spacing:0
                            RowLayout {
                                Layout.leftMargin:12;Layout.rightMargin:10;Layout.preferredHeight:36;spacing:7
                                Tool {text:"输出";tint:win.showHelp?"#a6acb8":"#ffffff";onClicked:win.showHelp=false
                                    Rectangle {visible:!win.showHelp;width:parent.width;height:2;color:"#419fff";anchors.bottom:parent.bottom}}
                                Tool {text:"快捷键";tint:win.showHelp?"#ffffff":"#a6acb8";onClicked:win.showHelp=true
                                    Rectangle {visible:win.showHelp;width:parent.width;height:2;color:"#419fff";anchors.bottom:parent.bottom}}
                                Item {Layout.fillWidth:true}
                                Tool {glyph:"trash";hint:"清空输出";onClicked:messages.clear()}
                                Tool {glyph:"close";hint:"隐藏输出";onClicked:win.showOutput=false}
                            }
                            ListView {
                                id:output
                                Layout.fillWidth:true;Layout.fillHeight:true;Layout.leftMargin:18;Layout.rightMargin:10
                                clip:true;visible:!win.showHelp;model:messages;spacing:4
                                ScrollBar.vertical: ScrollBar {}
                                delegate: RowLayout {
                                    required property string stamp
                                    required property string tag
                                    required property string body
                                    width:output.width;spacing:16
                                    Ink {text:parent.stamp;mono:true;color:"#8d97a8"}
                                    Ink {text:parent.tag;color:parent.tag==="错误"?"#ffa292":parent.tag==="提示"?"#dfbc81":"#76c3ff";font.pixelSize:12}
                                    Ink {text:parent.body;Layout.fillWidth:true;font.pixelSize:12;wrapMode:Text.WrapAnywhere;elide:Text.ElideNone}
                                }
                            }
                            Flickable {
                                visible:win.showHelp;Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:10
                                clip:true;contentHeight:shortcutText.implicitHeight
                                ScrollBar.vertical:ScrollBar{}
                                Ink {id:shortcutText;width:parent.width-12;wrapMode:Text.Wrap;elide:Text.ElideNone
                                    text:"F12 / Ctrl+单击   转到定义或定位设备、变量       Alt+F12   速览定义\nShift+F12   查找引用       F2   重命名符号       Alt+←   返回上一代码位置\n右键事件名   查找各工程中的发布和订阅\nCtrl+N   新建代码文件       Ctrl+Shift+N   新建工程       Ctrl+W   关闭标签\nCtrl+Space   工程补全       Tab   插入候选       Esc   关闭候选\nCtrl+S   保存草稿       Ctrl+B   资源管理器       Ctrl+J   输出\nCtrl+= / Ctrl+-   调整字号       右键工程可启用或停用"}
                            }
                        }
                    }
                }
                WatchPane {
                    studio:win
                    visible:win.showWatch && (panes.width>=880 || !win.showExplorer)
                    SplitView.minimumWidth:218;SplitView.preferredWidth:Math.min(306,panes.width*0.215)
                    SplitView.maximumWidth:Math.max(218,panes.width*0.35)
                }
            }
        }
        Rectangle {
            color:"#0869ac";Layout.fillWidth:true;implicitHeight:25
            RowLayout {
                anchors.fill:parent;anchors.leftMargin:13;anchors.rightMargin:15;spacing:15
                Glyph {name:"workspace";color:"white";size:15}
                Ink {text:win.projectName;color:"white";font.pixelSize:12;Layout.maximumWidth:145}
                Ink {text:win.devices.length+" 台设备   "+win.workspace.variables.configuredRows.length+" 个变量";color:"white";font.pixelSize:12}
                Ink {Layout.fillWidth:true;text:"启用后可读写设备，随工作台启动";color:"white";font.pixelSize:12}
                Ink {text:win.codePane?"行 "+win.codePane.line+"，列 "+win.codePane.column:"";color:"white";font.pixelSize:12}
                Ink {text:"UTF-8      C#";color:"white";font.pixelSize:12}
            }
        }
    }

}
