pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import QtQuick.Dialogs as Dialogs
import Workbench.Editor
import "StudioCatalog.js" as Catalog
import "Bindings.js" as Code

ApplicationWindow {
    id:win
    objectName:"extensionStudio"
    required property var workspace
    property var access:null
    property bool persistent:!workspace.transientPreview
    readonly property bool editing:!persistent || !!access?.canConfigure
    readonly property string path:workspace.projectStore?.filePath || ""
    readonly property var devices:Catalog.entries(workspace.devicesData,true)
    property var projects:Catalog.templates()
    property var metadata:({})
    property bool loadFailed:false
    property bool initialized:false
    property bool materialized:false
    property bool workspaceReady:false
    property string codeAction:""
    readonly property alias outputModel:messages
    readonly property alias disk:files
    signal locateBinding(string deviceId,string pointKey)
    transientParent:null
    width:Math.min(1030,Screen.desktopAvailableWidth-40)
    height:Math.min(710,Screen.desktopAvailableHeight-64)
    minimumWidth:750;minimumHeight:480
    title:"扩展工程  ·  通讯调试工具"
    color:"#10161f"
    font.family:"Microsoft YaHei UI"
    palette.window:"#1d2634";palette.windowText:"#e4ebf5";palette.text:"#e4ebf5"
    palette.base:"#111722";palette.button:"#26354a";palette.buttonText:"#e4ebf5"
    palette.highlight:"#245d9c";palette.highlightedText:"white"
    Settings {
        id:storage
        location:StandardPaths.writableLocation(StandardPaths.AppLocalDataLocation)+"/studio-drafts.ini"
        category:Qt.md5(win.path)
    }
    readonly property StudioRuntime engine: StudioRuntime {
        studio:win
        onPlansChangedByUser:win.save()
        onCompleted:(ticket,result)=>files.respond(ticket,result)
    }
    readonly property string monitorUser:editing ? (access?.user||"") : ""
    readonly property var monitor:monitorLoader.item
    Loader {
        id:monitorLoader
        active:false
        sourceComponent:EventMonitorWindow {studio:win}
    }
    function openEventMonitor(topic="") {
        if(!editing || loadFailed || workspace.stopping || engine.quitting)return
        monitorLoader.active=true
        monitor.openTopic(topic)
    }
    function resetMonitor() {
        if(monitor)monitor.close()
        monitorLoader.active=false
        engine.history.pause(false)
        engine.history.clear()
    }
    onMonitorUserChanged:if(initialized)resetMonitor()
    ExtensionWorkspace {
        id:files
        onRequested:(ticket,data)=>win.request(ticket,data)
        onMessage:text=>win.log("VS Code",text)
        onCodeFinished:error=>{
            const install=win.codeAction==="install"
            win.codeAction=""
            if(win.editing && !win.workspace.stopping)
                win.log(error?"错误":"VS Code",error||(install?"插件已安装，请重新加载 VS Code 窗口":"已启动 VS Code 工作区"))
        }
    }
    ListModel {id:messages}
    property bool followOutput:true
    function showLatest(){
        if(followOutput)output.positionViewAtEnd()
    }
    function log(tag,text) {
        if(messages.count>=300)messages.remove(0)
        messages.append({stamp:Qt.formatTime(new Date(),"hh:mm:ss"),tag,body:String(text)})
        if(followOutput)Qt.callLater(showLatest)
    }
    function info(index) {
        const p=projects[index]
        if(!p)return {name:"",purpose:"",author:"",version:"",approved:""}
        return Object.prototype.hasOwnProperty.call(metadata,p.id)?metadata[p.id]:{name:p.name,purpose:p.purpose||"",author:"",version:"",approved:""}
    }
    function updateInfo(index,details) {
        if(!editing)return
        const copy=Object.assign({},metadata)
        copy[projects[index].id]=details
        metadata=copy
        refreshTimer.restart()
        save()
        workspace.journal.record(engine.source(projects[index].id),"授权",details.approved?"授权现场启停":"仅开发者可启停")
    }
    function pointsFor(index) {
        return Catalog.entries(workspace.variables.store.layout.byDevice.get(index)||[],false)
    }
    function save() {
        if(!persistent || !materialized || loadFailed)return
        const state={ids:projects.map(p=>p.id),metadata,plans:engine.plans,deployments:engine.deployments}
        storage.setValue("workspaceV3",JSON.stringify(state))
        storage.setValue("runAtStartup",Object.keys(engine.plans).length>0)
        storage.setValue("hasDelegatedTasks",projects.some((p,i)=>!!info(i).approved))
        storage.sync()
    }
    function restoreWorkspace(state) {
        const defaults=state?.widthExample?[widthTemplate()]:Catalog.templates()
        const ids=state?.ids||defaults.map(p=>p.id).concat(state?.custom||[])
        const names=new Set()
        for(const id of ids){
            if(!Catalog.validId(id)||names.has(id.toLowerCase()))throw Error("无效工程名 "+id)
            names.add(id.toLowerCase())
        }
        projects=ids.map(projectFor)
        metadata=state?.metadata||{}
        materialized=!!state?.deployments
        engine.deployments=state?.deployments||{}
        engine.plans=state?.plans||{}
        // Background startup must also exclude removed solutions before checking startup plans.
        reconcile(scanProjects())
    }
    function widthTemplate(){
        return {id:"WidthControl",name:"整线调宽",purpose:"通过 Hook 联锁三台本地 Modbus TCP 模拟设备"}
    }
    function projectFor(id) {
        if(id==="WidthControl")return widthTemplate()
        if(id==="CameraScan")return {id,name:"视界相机扫码",purpose:"PLC 请求扫码，通过 TCP 触发模拟相机，将条码写回 PLC 并等待确认"}
        if(id==="BarcodeToPlc")return {id,name:"扫码写入 PLC",purpose:"接收扫码枪报文，写入测试 PLC 并回读核对"}
        return Catalog.templates().find(p=>p.id===id)||{id,name:id}
    }
    function scanProjects() {
        const disk=files.scan()
        if(!disk.exists && !materialized)return null
        const found=new Set(Array.from(disk.ids).filter(Catalog.validId))
        // Keep the order of existing rows, then append the newly discovered solutions.
        const ids=projects.map(p=>p.id).filter(id=>found.delete(id))
        return ids.concat(Array.from(found))
    }
    function changed(ids) {
        return ids!==null && (!materialized || ids.length!==projects.length || ids.some((id,i)=>id!==projects[i].id))
    }
    function reconcile(ids) {
        if(!changed(ids))return true
        // Dialogs and asynchronous operations hold row indices. Never retarget them.
        const blocked=projects.some((p,i)=>ids[i]!==p.id && (engine.workers.has(p.id)||engine.checks.has(p.id)))
        if(blocked || properties.visible || confirm.visible){
            if(!pendingScan)log("工程","目录已变化。请先停止受影响的工程或完成当前操作，列表会自动刷新。")
            pendingScan=true
            return false
        }
        pendingScan=false
        function keepPresent(values) {
            const kept={}
            for(const id of ids)if(Object.prototype.hasOwnProperty.call(values,id))kept[id]=values[id]
            return kept
        }
        metadata=keepPresent(metadata)
        engine.plans=keepPresent(engine.plans)
        engine.deployments=keepPresent(engine.deployments)
        engine.states=keepPresent(engine.states)
        projects=ids.map(projectFor)
        materialized=true
        workspaceReady=false
        if(editing && ids.length)save()
        if(ids.length)log("工程","已同步 "+ids.length+" 个解决方案 · "+ids.join("、"))
        return true
    }
    property bool pendingScan:false
    Timer {
        interval:1500;repeat:true
        running:win.visible && win.editing && win.initialized && !win.loadFailed && !win.workspace.stopping
        onTriggered:{
            if(win.changed(win.scanProjects()))win.prepare()
            else win.pendingScan=false
        }
    }
    function prepare() {
        refreshTimer.stop()
        workspaceReady=syncWorkspace()
        if(codeAction==="prepare"){
            if(workspaceReady && !workspace.stopping){
                codeAction="open"
                files.openCode(false)
            }else codeAction=""
        }
        return workspaceReady
    }
    function syncWorkspace() {
        if(!initialized || loadFailed || !editing)return false
        try {
            if(!reconcile(scanProjects()))return false
            if(!materialized) {
                const example=workspace.extensionExample
                const singleExample=example==="WidthControl" || example==="CameraScan"
                if(singleExample)projects=[projectFor(example)]
                const entries=projects.map(p=>{
                    if(p.source)return [{path:p.id+".cs",source:p.source}]
                    const sources=files.exampleSources(p.id,example==="BarcodeToPlc")
                    if(!sources.length)throw Error("未找到内置示例 "+p.id)
                    return sources
                })
                const ids=projects.map(p=>p.id)
                if(example && !singleExample){
                    const sources=files.exampleSources(example)
                    if(!sources.length)throw Error("未找到内置示例 "+example)
                    ids.push(example)
                    entries.push(sources)
                }
                const error=files.initializeSources(ids,entries)
                if(error)throw Error(error)
                if(example && !singleExample){
                    projects=projects.concat([projectFor(example)])
                }
                materialized=true
                save()
            }
            if(!projects.length)throw Error("未找到完整工程。请确认同名 .sln 和 .csproj 已复制，再点击刷新。")
            const devices=Code.snapshot(win,true)
            const catalog=devices.map(d=>({id:d.id,name:d.name,alias:d.alias,protocol:d.protocol,
                    points:d.points.map(p=>({key:p.key,name:p.name,alias:p.alias,kind:p.kind,access:p.access,address:p.address,decimals:p.decimals}))}))
            const descriptions=projects.map((p,i)=>({id:p.id,name:info(i).name,purpose:info(i).purpose}))
            const error=files.refresh(projects.map(p=>p.id),Code.generate(devices,descriptions,workspace.lineRecords),catalog)
            if(error)throw Error(error)
            files.listen(!workspace.transientPreview)
            return true
        } catch(e) {log("错误",e);return false}
    }
    Timer {id:refreshTimer;interval:350;onTriggered:win.prepare()}
    property string lastCatalog:""
    function refreshSoon() {
        if(!initialized || !editing || !materialized)return
        // A note change refreshes IntelliSense without changing the authorized binding.
        const key=engine.binding()+JSON.stringify(workspace.variables.configuredRows.map(r=>r.note||""))
        if(lastCatalog!==key){lastCatalog=key;refreshTimer.restart()}
    }
    function addDraft(id) {
        if(!editing || loadFailed || !Catalog.validId(id) || !reconcile(scanProjects()))return false
        if(projects.some(p=>p.id.toLowerCase()===id.toLowerCase()) || (projects.length && !prepare()))return false
        const error=files.create(id,[{path:"Main.cs",source:Catalog.entry(id)}])
        if(error){log("错误",error);return false}
        return prepare()
    }
    function openCode(install=false) {
        if(codeAction || !initialized || loadFailed || !editing || workspace.stopping)return
        log("VS Code",install?"正在安装 Workbench 插件…":"正在打开 VS Code 工作区…")
        // Showing this window and editing the catalog already synchronize the files.
        // If a change is debounced, launch once that refresh has succeeded.
        if(!install && (!workspaceReady || refreshTimer.running || changed(scanProjects()))){
            codeAction="prepare"
            if(!refreshTimer.running)refreshTimer.start()
            return
        }
        codeAction=install?"install":"open"
        files.openCode(install)
    }
    function toggleProject(index) {
        if(!editing || workspace.transientPreview || loadFailed)return
        const id=projects[index].id
        if(engine.workers.has(id))engine.stop(id,"开发者停止 · "+(access?.user||""))
        else engine.loadGenerated(index,"start")
    }
    function request(ticket,data) {
        const fail=error=>files.respond(ticket,{error})
        if(!editing || loadFailed || workspace.stopping)return fail("请先在 Qt 登录工程师账号")
        if(data.op==="monitorEvents"){
            openEventMonitor(String(data.topic||""))
            return files.respond(ticket,{ok:true})
        }
        if(data.op==="locate"){
            const device=devices.findIndex(d=>d.row.id===data.device)
            if(device<0 || (data.key && workspace.variables.rowFor(data.key)?.device!==device))return fail("绑定已变化，请刷新")
            locateBinding(data.device,data.key||"")
            return files.respond(ticket,{ok:true})
        }
        if(data.op==="list"){
            if(!visible && changed(scanProjects()))prepare()
            return files.respond(ticket,{projects:projects.map(p=>({id:p.id,state:engine.status(p.id)}))})
        }
        if(data.op==="new"){
            win.showNormal();win.raise();win.requestActivate()
            createDialog.open()
            return files.respond(ticket,{ok:true})
        }
        const i=projects.findIndex(p=>p.id===data.id)
        if(i<0)return fail("找不到工程")
        if(data.op==="export"){
            win.showNormal();win.raise();win.requestActivate()
            destination.project=data.id
            destination.open()
            return files.respond(ticket,{ok:true})
        }
        if(data.op==="logs"){
            const lines=[]
            for(let j=0;j<messages.count;j++){
                const m=messages.get(j)
                if(m.tag===data.id || m.body.startsWith(data.id+" · "))lines.push(m.stamp+" "+m.body)
            }
            return files.respond(ticket,{lines})
        }
        const action=data.op
        if(confirm.visible || !engine.canRequest(data.id,action))
            return fail("请先检查 Qt 中的运行状态或待确认请求")
        confirm.ticket=ticket
        confirm.projectId=data.id
        confirm.action=action
        win.showNormal();win.raise();win.requestActivate()
        confirm.open()
    }
    onEditingChanged:if(initialized && !editing){
        resetMonitor()
        workspaceReady=false
        if(codeAction==="prepare")codeAction=""
        else if(codeAction)files.cancelCode()
        files.listen(false)
        confirm.close();properties.close();createDialog.close()
        engine.workers.forEach(w=>{if(w.debug)engine.stop(w.id,"调试账号退出")})
    }
    onVisibleChanged:{
        if(visible && initialized && editing)prepare()
        else if(!visible && confirm.visible)confirm.close()
    }
    Component.onCompleted:{
        try{
            const error=files.initialize(path,!persistent)
            if(error)throw Error(error)
            const raw=persistent?storage.value("workspaceV3","null"):"null"
            const saved=JSON.parse(raw)
            restoreWorkspace(saved)
            if(persistent && saved?.deployments && !workspace.transientPreview && workspace.readableProject)
                engine.router.prune(files.runtime(),saved.deployments)
            initialized=true
            if(visible && editing)prepare()
            if(!workspace.transientPreview && workspace.readableProject)
                projects.forEach((p,i)=>{
                    const hash=engine.plans[p.id]
                    if(typeof hash==="string" && hash)engine.start(i,hash)
                })
        }catch(error){loadFailed=true;log("错误",error)}
    }

    TaskProperties {id:properties;studio:win}
    Dialogs.FolderDialog {
        id:destination
        property string project
        onAccepted:if(win.editing)win.log("导出",files.exportSource(selectedFolder,project)||"已导出 "+project+".sln")
    }
    Dialog {
        id:confirm
        objectName:"externalRequest"
        property int ticket
        property string projectId
        property string action
        modal:true;anchors.centerIn:parent;width:440;title:"VS Code 请求"
        standardButtons:Dialog.Ok|Dialog.Cancel
        contentItem:Ink {wrapMode:Text.Wrap;elide:Text.ElideNone
            text:({start:"启动",stop:"停止",restart:"重启",debug:"启动调试"})[confirm.action]+"  ·  "+confirm.projectId+
                (confirm.action==="stop"?"\n\n停止后将取消自动启动，已发出的设备操作无法撤回。":
                "\n\n将校验并加载 VS 已生成的版本。扩展可读写现场设备，请确认工程可信。")}
        onAccepted:{
            const t=ticket
            ticket=0
            const index=win.projects.findIndex(p=>p.id===projectId)
            if(index<0 || !win.editing || !engine.canRequest(projectId,action))
                return files.respond(t,{error:"权限或状态已变化"})
            if(action==="stop"){win.toggleProject(index);files.respond(t,{ok:true})}
            else engine.loadGenerated(index,action,t)
        }
        onRejected:if(ticket){files.respond(ticket,{error:"Qt 已取消请求"});ticket=0}
        onClosed:Qt.callLater(()=>{
            if(ticket && !visible){files.respond(ticket,{error:"Qt 已取消请求"});ticket=0}
        })
    }
    Dialog {
        id:createDialog
        anchors.centerIn:parent;width:380;modal:true;title:"新建 C# 解决方案"
        contentItem:ColumnLayout {
            TextField {id:nameField;Layout.fillWidth:true;placeholderText:"工程标识，例如 Inspection";maximumLength:32}
            Ink {text:"使用英文字母、数字或下划线，开头不能为数字。";font.pixelSize:12}
            RowLayout {
                Item {Layout.fillWidth:true}
                Tool {text:"取消";onClicked:createDialog.close()}
                Tool {primary:true;text:"创建";enabled:Catalog.validId(nameField.text) && !win.projects.some(p=>p.id.toLowerCase()===nameField.text.toLowerCase())
                    onClicked:{if(win.addDraft(nameField.text))createDialog.close()}}
            }
        }
        onOpened:{nameField.text="";nameField.forceActiveFocus()}
    }
    Shortcut {sequence:"Ctrl+Shift+N";enabled:createProject.enabled && !createDialog.visible;onActivated:createDialog.open()}
    ColumnLayout {
        anchors.fill:parent;anchors.margins:20;spacing:12
        RowLayout {
            spacing:10
            Ink {text:"扩展工程";font.pixelSize:21;font.bold:true}
            Ink {text:win.projects.length+(win.width<830?" 个":" 个解决方案");color:"#a4b4ca";Layout.fillWidth:true;Layout.minimumWidth:0}
            Tool {objectName:"refreshProjects";text:"刷新";glyph:"refresh";hint:"重新扫描工程目录并同步 VS Code 工作区"
                enabled:win.editing && !win.loadFailed && !win.codeAction;onClicked:win.prepare()}
            Tool {objectName:"monitorEvents";text:"事件监控";hint:"查看运行时的事件数据和订阅回执"
                enabled:win.editing && !win.loadFailed;onClicked:win.openEventMonitor()}
            Tool {id:createProject;text:"新建工程";enabled:win.editing && !win.loadFailed && !win.codeAction;onClicked:createDialog.open()}
            Tool {objectName:"installCodePlugin";text:win.codeAction==="install"?"正在安装…":"安装 VS Code 插件"
                enabled:win.editing && win.initialized && !win.loadFailed && !win.codeAction;onClicked:win.openCode(true)}
            Tool {objectName:"openCodeWorkspace";primary:true;text:win.codeAction==="prepare"?"同步工作区…":win.codeAction==="open"?"正在打开…":"在 VS Code 中打开"
                enabled:win.editing && win.initialized && !win.loadFailed && !win.codeAction;onClicked:win.openCode()}
        }
        TextField {
            Layout.fillWidth:true;readOnly:true;selectByMouse:true;font.pixelSize:12;color:"#acc6eb"
            text:win.initialized?files.root()+"/Workbench.code-workspace":""
            background:Rectangle {color:"#172131";radius:5}
        }
        Ink {text:"请先在 VS Code 或 Visual Studio 生成工程，再启动或重启。工作台只加载已生成的版本，运行中的工程可读写设备。"
            Layout.fillWidth:true;color:"#c3cfe0";wrapMode:Text.Wrap}
        ListView {
            id:list
            Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:7
            Ink {anchors.centerIn:parent;visible:!win.projects.length;color:"#a4b4ca"
                text:"暂无完整工程。复制解决方案文件夹后点击「刷新」，或点击「新建工程」。"}
            ScrollBar.vertical:ScrollBar {}
            model:win.projects
            delegate:Rectangle {
                id:row
                required property var modelData
                required property int index
                readonly property string key:modelData.id
                readonly property string state:win.engine.status(key)
                readonly property var meta:win.info(index)
                readonly property var release:win.engine.deployments[key]
                readonly property bool busy:win.engine.busyIds.includes(key)
                readonly property bool ready:!busy && !win.workspace.transientPreview && win.editing
                readonly property bool active:["运行中","等待调试","启动中","停止中"].includes(state)
                width:list.width-12;height:84;radius:7;color:"#192332";border.color:"#2a394d"
                RowLayout {
                    anchors.fill:parent;anchors.margins:14;spacing:8
                    Rectangle {implicitWidth:4;Layout.fillHeight:true;radius:2;color:row.state==="运行中"?"#42d8a0":row.state==="失败"?"#ff717f":"#679ee4"}
                    ColumnLayout {
                        Layout.fillWidth:true;spacing:5
                        RowLayout {
                            Ink {text:row.meta.name;font.pixelSize:15;font.bold:true;Layout.maximumWidth:row.width*0.21}
                            Ink {text:row.busy&&row.state==="运行中"?"运行中 · 校验中":row.state;color:row.state==="运行中"?"#42d8a0":row.state==="失败"?"#ff8792":"#9fb9db"}
                            Ink {visible:!!row.meta.approved;text:"已授权";color:"#53d4ac"}
                        }
                        Ink {mono:true;Layout.fillWidth:true;color:"#adbed4";text:row.key+".sln"+(row.release?"   ·   "+row.release.version.slice(0,12):"")}
                    }
                    Tool {text:"导出";onClicked:{destination.project=row.key;destination.open()}}
                    Tool {text:"属性";hint:"工程信息与现场启停授权";onClicked:properties.edit(row.index)}
                    Tool {text:"重启";glyph:"refresh";tint:"#8fcaff";hint:"校验 VS 生成的版本，通过后再切换"
                        visible:row.state==="运行中" && !win.engine.workers.get(row.key)?.debug
                        enabled:row.ready;opacity:enabled?1:0.46;onClicked:win.engine.restart(row.index)}
                    Tool {text:row.active?"停止":"启动";glyph:row.active?"stop":"start";tint:row.active?"#ff979c":"#9eb4ce"
                        primary:enabled&&!row.active;opacity:enabled?1:0.46
                        enabled:row.active ? row.state!=="停止中" : row.ready
                        onClicked:win.toggleProject(row.index)}
                }
            }
        }
        RowLayout {
            Layout.fillWidth:true
            Ink {text:"校验与运行输出";font.bold:true}
            Ink {Layout.fillWidth:true;text:win.followOutput?"":"已暂停跟随";color:"#eeb96c"}
            Tool {
                objectName:"followStudioOutput"
                text:win.followOutput?"自动滚动":"回到最新";selected:win.followOutput
                hint:win.followOutput?"暂停自动滚动，继续接收输出":"回到最新输出并自动滚动"
                onClicked:{win.followOutput=!win.followOutput;win.showLatest()}
            }
        }
        Rectangle {
            Layout.fillWidth:true;Layout.preferredHeight:Math.min(180,win.height*0.24)
            color:"#0b1018";radius:6;border.color:"#273446"
            ListView {
                id:output;objectName:"studioOutput";anchors.fill:parent;anchors.margins:10;clip:true;model:messages;spacing:3
                onContentYChanged:if((moving || outputBar.pressed) && !atYEnd)win.followOutput=false
                ScrollBar.vertical:ScrollBar {id:outputBar}
                delegate:Ink {
                    required property string stamp
                    required property string tag
                    required property string body
                    width:output.width-12;text:stamp+"  "+tag+"  "+body;mono:true;font.pixelSize:12
                    wrapMode:Text.Wrap;elide:Text.ElideNone;color:tag==="错误"?"#ff9e9e":"#b5cce7"
                }
                Ink {visible:!output.count;text:"暂无输出";color:"#7f96b5"}
            }
        }
    }
}
