pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Theme
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import Workbench.Mes
import Workbench.Lines
import Workbench.Devices
import Workbench.Templates
import Workbench.Variables
import Workbench.Log
import Workbench.Settings
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Dialogs as Dialogs
import "../Domain/BindingCatalog.js" as Bindings
import "../Domain/DeviceStatus.js" as Status
import "../Domain/WebExchange.js" as Exchange
import "../Domain/MesObservations.js" as Observations

ApplicationWindow {
    id: win
    width: Math.max(minimumWidth, Math.min(1440, Screen.width - 32, Screen.desktopAvailableWidth - 32))
    height: Math.max(minimumHeight, Math.min(900, Screen.height - 64, Screen.desktopAvailableHeight - 64))
    minimumWidth: 600
    minimumHeight: 300
    visible: true
    property real captionButtonsWidth: Qt.platform.os === "windows" ? 144 : 0
    readonly property bool fullScreenActive: visibility === Window.FullScreen
    property bool restoreMaximized: false
    function toggleFullScreen() {
        if (fullScreenActive) {
            if (restoreMaximized) showMaximized()
            else showNormal()
        } else {
            restoreMaximized = visibility === Window.Maximized
            showFullScreen()
        }
    }
    property string section: "devices"
    readonly property bool narrowNavigation: width < 1100
    property bool compactNavigation: narrowNavigation
    onNarrowNavigationChanged: compactNavigation = narrowNavigation
    property var previousPages: []
    property var nextPages: []
    property var wallpaperCatalog: null
    property string preferredTheme: ""
    readonly property string themeId: t.choices.some(p => p.id === preferredTheme)
        ? preferredTheme : (t.localChoices[0]?.id || "dark")
    property bool systemAnimationsEnabled: true
    readonly property bool lightMode: !t.dark
    property var runtime: null
    property var remoteAccess: null
    property var appUpdater: null
    RemoteBridge {
        id:browserBridge
        workspace:win; variables:vars; pages:secondary; monitor:fieldMonitor
    }
    function remoteRequest(action,args){return browserBridge.dispatch(action,args)}
    function normalizeRemoteLines(lines){return lineSchema.migrateLines(lines,devicesData,vars.variableRows)}
    property var projectStore: null
    property bool transientPreview: false
    property bool openManualOnStart: false
    property bool explicitTheme: false
    property bool trayAvailable: false
    property string closeAction: "ask"
    property bool realExitRequested: false
    property bool minimizedToTrayFlag: false
    property bool workspaceReady: false
    property bool configDirty: false
    property bool readableProject: true
    property string saveProblem: ""
    property var stagedImport: null
    property var importedAlarmHistory: []
    property int removingDevice: -1
    property bool discardOnClose: false
    property int selectedDevice: -1
    property bool returningToSolo: false
    property string returnContextPage: ""
    property string returnContextLabel: ""
    property string feedback: ""
    readonly property var names: ({mes:"MES 监控",lines:"产线配置",devices:"设备管理",variables:"变量配置",templates:"寄存器模板",log:"通讯日志",settings:"系统设置"})
    property var devicesData: []
    readonly property int onlineCount: devicesData.filter(d=>d.online).length
    title: names[section] || "通讯调试工具"
    color: t.base
    font.family: t.font
    WorkbenchTheme {
        id:t; themeId:win.themeId; wallpaperCatalog:win.wallpaperCatalog
        onWallpaperDarkLockedChanged: if (win.workspaceReady && win.projectStore && !win.transientPreview)
                                          win.projectStore.setWallpaperDarkLocked(wallpaperDarkLocked)
        onWallpaperTransparencyChanged: if (win.workspaceReady && win.projectStore && !win.transientPreview)
                                            wallpaperSave.restart()
        motionEnabled:win.systemAnimationsEnabled && !win.transientPreview && win.visible
        onMotionEnabledChanged: if (!motionEnabled && pageEntrance?.running) pageEntrance.complete()
    }

    // Native popup controls also follow the selected theme.
    palette.window: t.surface
    palette.windowText: t.ink
    palette.base: t.recessed
    palette.alternateBase: t.elevated
    palette.text: t.ink
    palette.button: t.elevated
    palette.buttonText: t.ink
    palette.highlight: t.accent
    palette.highlightedText: t.accentText
    palette.accent: t.accent
    palette.placeholderText: t.dim
    palette.toolTipBase: t.elevated
    palette.toolTipText: t.ink
    // Attached hints share one Qt Quick Controls tooltip across the workbench.
    readonly property ToolTip sharedToolTip: head.ToolTip.toolTip
    Binding { target: win.sharedToolTip?.background ?? null; property: "radius"; value: t.buttonRadius }
    Binding { target: win.sharedToolTip?.background?.border ?? null; property: "color"; value: t.borderStrong }

    function showNotice(message, level, source) {
        feedback = message
        logOnly(message, level, source)
        noticeTimer.restart()
        if (!transientPreview && toastBanner) toastBanner.show(message, level || "INF", source || "")
    }
    function openVariablesFromContext(deviceId, fromPage, label) {
        const idx = devicesData.findIndex(d => d.id === deviceId)
        if (idx >= 0) selectedDevice = idx
        returningToSolo = false
        returnContextPage = fromPage
        returnContextLabel = label
        showPage("variables")
    }
    function quarantineCorruptProject() {
        if (!projectStore) return
        const res = projectStore.quarantineCurrent()
        if (res.error) { showNotice("隔离失败 · " + res.error, "ERR", "工程文件"); return }
        readableProject = true
        saveProblem = ""
        const err = projectStore.save(document(), true)
        if (err) { saveProblem = err; showNotice("新建空工程失败 · " + err, "ERR", "工程文件"); return }
        showNotice("已将损坏文件隔离至 " + (res.movedTo || "quarantine/") + " 并新建空工程", "WRN", "工程文件")
    }
    function handleGuideJump(guide) {
        if (!guide) return
        if (guide.page === "lines") {
            Qt.callLater(() => secondary.focusLineMissingPoint(guide.lineId || "", guide.stationId || "", guide.role || ""))
        } else if (guide.page === "variables" && guide.deviceId) {
            const idx = devicesData.findIndex(d => d.id === guide.deviceId)
            if (idx >= 0) selectedDevice = idx
            returnContextPage = "mes"
            returnContextLabel = "返回 MES 监控"
        }
    }
    // Field-project messages also go to the daily log file next to the project.
    function logOnly(message, level, source) {
        secondary.record(message,level,source)
        if(projectStore && !transientPreview)projectStore.appendLog(level || "INF",source || "现场工程",message)
    }
    LineSchema { id:lineSchema }
    function updateSolo(lineId, originalId, binding) {
        const line=secondary.lineRecords.find(l=>l.id===lineId)
        if(!line) { showNotice("这条产线已移除，请重新选择产线"); return }
        const solos=(line.solos || []).slice()
        const index=solos.findIndex((s,i)=>(s.id || ("legacy-solo:"+lineId+":"+i))===originalId)
        if(originalId && index<0) { showNotice("这张设备卡片已移除"); return }
        if(binding) {
            const catalog=Bindings.create(devicesData,vars.variableRows,vars.rowPositions)
            const existing=index<0?null:solos[index]
            if(binding.deviceId!==existing?.deviceId && (line.stations||[]).concat(solos).some(s=>s.deviceId===binding.deviceId)){
                showNotice("该设备已在本线上，请选择其他设备");return
            }
            if(!catalog.byDevice[binding.deviceId] ||
                    binding.metrics.some(m=>!Bindings.point(catalog,m.variableKey,binding.deviceId,"read"))) {
                showNotice("设备或变量已变更，请重新选择"); return
            }
            if(index<0) solos.push(binding)
            else solos[index]=binding
        } else if(index>=0) solos.splice(index,1)
        else return
        if(secondary.updateSolos(lineId,solos))showNotice(binding ? "已保存离散设备配置" : "已从产线移除离散设备")
    }
    function deviceConfig(d) {
        const copy=Object.assign({},d)
        delete copy.online; delete copy.state; delete copy.lastError
        return copy
    }
    function document() {
        const data={format:"CommunicationWorkbench",version:1,devices:devicesData.map(deviceConfig),
                variables:vars.exportConfig(),lines:secondary.lineRecords,templates:secondary.templateRecords}
        if(importedAlarmHistory.length)data.importedAlarmHistory=importedAlarmHistory
        return data
    }
    function changed() {
        if (workspaceReady && projectStore && !transientPreview) { configDirty=true; saveTimer.restart() }
    }
    function saveLineRecords(records){
        if(!projectStore || transientPreview)return ""
        const data=Object.assign({},document(),{lines:records})
        const error=readableProject ? projectStore.save(data) : "原工程无法读取，请先导出当前配置"
        saveProblem=error
        if(!error){configDirty=false;saveTimer.stop()}
        return error
    }
    function persist() {
        saveTimer.stop()
        if (!configDirty || !projectStore || transientPreview) return true
        const problem=readableProject ? projectStore.save(document()) : "原工程无法读取，可导出当前配置后导入有效工程"
        if (problem && problem!==saveProblem) showNotice(problem,"ERR","工程文件")
        saveProblem=problem
        if(!problem)configDirty=false
        return !problem
    }
    function disconnectAll() {
        if(runtime) devicesData.forEach(d=>runtime.disconnectDevice(d.id))
    }
    function applyDocument(data) {
        fieldMonitor.resetSession()
        // Materialize nested QVariantList values as JavaScript arrays for the editable QML models.
        data=JSON.parse(JSON.stringify(data))
        importedAlarmHistory=data.importedAlarmHistory || []
        selectedDevice=-1
        devicesData=data.devices.map(d=>Object.assign(deviceConfig(d),{online:false,state:"未连接"}))
        vars.loadConfig(data.variables)
        secondary.resetWorkspace(lineSchema.migrateLines(data.lines,devicesData,vars.variableRows),data.templates)
    }
    function connectSavedDevices() {
        for(const d of devicesData)if(d.autoConnect!==false && Status.canConnect(d))runtime.connectDevice(d.id,deviceConfig(d))
    }
    function updateDevices(records) {
        const reconnect=[]
        records=records.map(d=>{
            const old=devicesData.find(item=>item.id===d.id)
            if(old && (old.autoConnect!==false)===(d.autoConnect!==false) && ["endpoint","protocol","transport","order","station","rack","slot","timeoutMs","minIoIntervalMs"].every(key=>old[key]===d[key]))
                return Object.assign({},d,{online:old.online,state:old.state,lastError:old.lastError||""})
            if(old && runtime && !transientPreview)runtime.disconnectDevice(old.id)
            if(d.autoConnect!==false)reconnect.push(d)
            return Object.assign(deviceConfig(d),{online:false,state:"未连接"})
        })
        devicesData=records
        if(!transientPreview && runtime)for(const d of reconnect)runtime.connectDevice(d.id,deviceConfig(d))
        changed()
    }
    function connection(index,open) {
        if(!runtime || transientPreview) return
        const d=devicesData[index]
        if(!d)return
        if(open!==(d.autoConnect!==false)){
            devicesData=devicesData.map((record,i)=>i===index?Object.assign({},record,{autoConnect:open}):record)
            changed()
        }
        if(open){if(Status.canConnect(d))runtime.connectDevice(d.id,deviceConfig(d))}
        else runtime.disconnectDevice(d.id)
    }
    function deleteDevice(index=removingDevice,removeVariables=true) {
        if(index<0 || !devicesData[index])return
        runtime.disconnectDevice(devicesData[index].id)
        vars.removeDeviceAt(index,removeVariables)
        selectedDevice=selectedDevice===index?-1:selectedDevice>index?selectedDevice-1:selectedDevice
        devicesData=devicesData.filter((_,i)=>i!==index)
        changed()
    }
    function importDocument() {
        if(!stagedImport)return
        const data=JSON.parse(JSON.stringify(stagedImport))
        try {
            data.lines=lineSchema.migrateLines(data.lines,data.devices,data.variables)
            const history=Observations.mergeHistory(importedAlarmHistory,data.importedAlarmHistory||[])
            if(history.length)data.importedAlarmHistory=history
        } catch(error) {
            showNotice("导入失败 · "+error.message,"ERR","工程导入");return
        }
        const error=projectStore.save(data,true)
        if(error){showNotice(error,"ERR","工程导入");return}
        workspaceReady=false;saveTimer.stop();disconnectAll()
        readableProject=true;configDirty=false;saveProblem=""
        applyDocument(data);stagedImport=null;workspaceReady=true
        if(!transientPreview)connectSavedDevices()
        showNotice("已导入现场工程，并按设备配置连接")
    }
    Component.onCompleted: {
        if (projectStore) {
            const saved = projectStore.preferences
            t.wallpaperDarkLocked = saved.wallpaperDarkLocked === true
            t.wallpaperTransparency = saved.wallpaperTransparency ?? -1
            closeAction = saved.closeAction || "ask"
            if (!explicitTheme && !transientPreview && saved.hasTheme)
                preferredTheme = saved.theme
        }
        if (projectStore) {
            const loaded = projectStore.load()
            readableProject = !loaded.error
            applyDocument(loaded.project || {devices:[], variables:[], lines:[], templates:[]})
            if (loaded.error) {
                saveProblem = loaded.error
                showNotice("读取现场工程失败 · " + loaded.error, "ERR", "工程文件")
            } else if (loaded.missing && !transientPreview) {
                saveProblem = projectStore.save(document())
                if (saveProblem) showNotice("创建现场工程失败 · " + saveProblem, "ERR", "工程文件")
            }
        }
        workspaceReady=true
        if (openManualOnStart) Qt.callLater(() => manualDialog.openForSection(win.section))
        if (runtime && readableProject && !transientPreview) connectSavedDevices()
    }
    function chooseTheme(key) {
        const next = t.choices.find(p => p.id === key)
        if (!next) return
        // Keep text legible throughout a switch between light and dark workspaces.
        t.blendSurfaces = t.dark === next.dark
        preferredTheme = key
        if (workspaceReady && projectStore && !transientPreview) projectStore.setPreferences(!next.dark, key)
    }
    function updateCloseAction(action) {
        closeAction = (action === "tray" || action === "exit") ? action : "ask"
        if (workspaceReady && projectStore && !transientPreview)
            projectStore.setCloseAction(closeAction)
    }
    function minimizeToTray() {
        if (wallpaperSave.running) {
            wallpaperSave.stop()
            projectStore.setWallpaperTransparency(t.wallpaperTransparency)
        }
        persist()
        minimizedToTrayFlag = true
        win.hide()
    }
    function requestRealExit() {
        realExitRequested = true
        if (!win.close()) {
            win.setWindowStates(win.windowStates & ~Qt.WindowMinimized)
            win.show()
            win.raise()
            win.requestActivate()
        }
    }
    onClosing: event=>{
        if (wallpaperSave.running) {
            wallpaperSave.stop()
            projectStore.setWallpaperTransparency(t.wallpaperTransparency)
        }
        if (!realExitRequested && !discardOnClose && trayAvailable && !transientPreview) {
            event.accepted = false
            if (closeAction === "tray") {
                minimizeToTray()
            } else if (closeAction === "exit") {
                requestRealExit()
            } else {
                rememberCloseChoice.checked = false
                closeChoiceDialog.open()
            }
            return
        }
        if(!discardOnClose && !persist()){
            event.accepted=false
            realExitRequested=false
            unsavedDialog.open()
            return
        }
        if (trayAvailable && !transientPreview) Qt.quit()
    }
    Timer {
        id: wallpaperSave; interval: 180
        onTriggered: win.projectStore.setWallpaperTransparency(t.wallpaperTransparency)
    }
    Timer {id:saveTimer;interval:140;onTriggered:win.persist()}
    // Silent background update check 5 s after launch when enabled by operator.
    Timer {
        interval: 5000; repeat: false
        running: win.workspaceReady && !win.transientPreview && !!win.appUpdater && win.appUpdater.autoCheck && win.appUpdater.feedUrl.length > 0
        onTriggered: win.appUpdater.checkForUpdates(true)
    }
    Connections {
        target: win.appUpdater
        function onUpdateDiscovered(version, notes) {
            win.showNotice("发现新版本 v" + version + "，可在「系统设置 → 关于与更新」一键下载升级", "INF", "在线更新")
        }
    }
    Connections {
        target:win.runtime
        function onDeviceStateChanged(id,state,message) {
            if(!win.workspaceReady) return
            const idx=win.devicesData.findIndex(d=>d.id===id)
            if(idx<0)return
            const record=win.devicesData[idx]
            const previous=Status.code(record)
            // Automatic retries flip between 重连中 and 连接中; only the first drop and the recovery are announced.
            const retrying=previous==="reconnecting" && (state==="connecting" || state==="reconnecting")
            const next=retrying?"reconnecting":state
            const detail=message || (retrying?record.lastError:"") || ""
            if(previous===next && (record.lastError||"")===detail)return
            win.devicesData=win.devicesData.map((d,i)=>i===idx?Object.assign({},d,{online:next==="online",state:next,lastError:detail}):d)
            if(!retrying)win.showNotice(record.name+" · "+Status.labels[next]+(message?" · "+message:""),state==="error"||state==="reconnecting"?"ERR":"INF","通讯")
        }
    }
    function goToPage(page, direction) {
        if(page!=="variables"){ returningToSolo=false; returnContextPage=""; returnContextLabel="" }
        section=page
        // Keep a transition already in flight when navigation keys are repeated.
        if (t.motionEnabled && !pageEntrance.running) {
            pageViewport.direction = direction
            pageEntrance.start()
        }
    }
    function showPage(page) {
        if (!names[page] || page === section)
            return
        previousPages=previousPages.concat(section).slice(-60)
        nextPages=[]
        goToPage(page, 1)
    }
    function historyStep(forward) {
        const source=forward?nextPages:previousPages
        if(!source.length)return
        const destination=source[source.length-1]
        if(forward){previousPages=previousPages.concat(section);nextPages=source.slice(0,-1)}
        else{nextPages=nextPages.concat(section);previousPages=source.slice(0,-1)}
        goToPage(destination, forward ? 1 : -1)
    }
    function pageShortcut(forward) {
        for(let item=activeFocusItem;item;item=item.parent)
            if(item===Overlay.overlay)return
        historyStep(forward)
    }
    Shortcut {sequences:[StandardKey.Back];enabled:win.previousPages.length>0;onActivated:win.pageShortcut(false)}
    Shortcut {sequences:[StandardKey.Forward];enabled:win.nextPages.length>0;onActivated:win.pageShortcut(true)}
    Shortcut { sequence: "F11"; autoRepeat: false; onActivated: win.toggleFullScreen() }
    Connections {
        target: win.contentItem.Keys
        function onPressed(event) {
            if (event.key === Qt.Key_Escape && win.fullScreenActive && !event.isAutoRepeat) {
                event.accepted = true
                win.toggleFullScreen()
            }
        }
    }
    function openDevice(index) { selectedDevice=index; showPage("variables") }
    function configureSoloVariables(deviceId) {
        const index=devicesData.findIndex(d=>d.id===deviceId)
        if(index<0){showNotice("绑定设备已移除");return}
        returningToSolo=true
        openDevice(index)
    }
    function returnToSolo() {
        showPage("mes")
        fieldMonitor.resumeSolo()
    }
    function countFor(key) {
        switch (key) {
        case "mes": return String(fieldMonitor.alarmCount)
        case "lines": return String(secondary.lineCount)
        case "devices": return onlineCount + "/" + devicesData.length
        case "variables": return String(vars.rowCount)
        case "templates": return String(secondary.templateCount)
        case "log": return String(secondary.issueCount)
        default: return ""
        }
    }
    Dialogs.FileDialog {
        id:exportDialog
        title:"导出现场工程";fileMode:Dialogs.FileDialog.SaveFile
        nameFilters:["工程 JSON (*.json)"];defaultSuffix:"json"
        onAccepted:{
            const error=win.projectStore.exportFile(selectedFile,win.document())
            win.showNotice(error || "现场工程已导出",error?"ERR":"INF","工程文件")
        }
    }
    Dialogs.FileDialog {
        id:importDialog
        title:"导入现场工程";fileMode:Dialogs.FileDialog.OpenFile;nameFilters:["工程 JSON (*.json)"]
        onAccepted:{
            const result=win.projectStore.importFile(selectedFile)
            if(result.error){win.showNotice(result.error,"ERR","工程导入");return}
            win.stagedImport=result.project
            replaceDialog.open()
        }
    }
    Dialogs.FolderDialog {
        id:webFolder;title:"选择 WebMaster 的 config 目录"
        onAccepted:{
            const pack=win.projectStore.readWebDirectory(selectedFolder)
            try{
                if(pack.error)throw Error(pack.error)
                win.stagedImport=Exchange.project(pack)
                replaceDialog.open()
            }catch(e){win.showNotice("Web 工程导入失败 · "+e.message,"ERR","工程导入")}
        }
    }
    component ConfirmAction: WorkbenchDialog { theme:t;
        id:confirm
        property string message: ""
        property string buttonText: "确认"
        parent:Overlay.overlay;anchors.centerIn:parent;width:394;modal:true;focus:true
        padding:16
        contentItem: Word {text:confirm.message;wrapMode:Text.Wrap;elide:Text.ElideNone}
        footer:DialogButtonBox {
            ShellButton {theme:t;text:"取消";DialogButtonBox.buttonRole:DialogButtonBox.RejectRole}
            ShellButton {theme:t;text:confirm.buttonText;danger:true;DialogButtonBox.buttonRole:DialogButtonBox.AcceptRole}
        }
    }
    ConfirmAction {id:replaceDialog;title:"导入现场工程";buttonText:"导入并连接";message:"将载入 "+(win.stagedImport?.devices?.length||0)+" 台设备、"+(win.stagedImport?.variables?.length||0)+" 个变量及 "+(win.stagedImport?.lines?.length||0)+" 条产线，替换当前配置并连接启用的设备。"+(win.stagedImport?.importedAlarmHistory?.length?"将合并 "+win.stagedImport.importedAlarmHistory.length+" 条恢复记录，去重后保留最近 200 条。":"");onAccepted:win.importDocument();onRejected:win.stagedImport=null}
    ConfirmAction {
        id:removeDialog;title:"删除设备";buttonText:"删除"
        readonly property int count:vars.configuredRows.filter(r=>r.device===win.removingDevice).length
        onAboutToShow:removePoints.checked=true
        contentItem:ColumnLayout {
            Word {Layout.fillWidth:true;text:"删除「"+(win.devicesData[win.removingDevice]?.name||"")+"」？产线中关联的点位需要重新选择。";wrapMode:Text.Wrap;elide:Text.ElideNone}
            WorkbenchCheckBox {id:removePoints;theme:t;objectName:"removeDeviceVariables";visible:removeDialog.count>0;text:"同时删除设备的 "+removeDialog.count+" 条变量"}
            Word {visible:removePoints.visible&&!removePoints.checked;Layout.fillWidth:true;text:"变量将保留在原路由下，可在变量配置中重新绑定或清理。";wrapMode:Text.Wrap}
        }
        onAccepted:win.deleteDevice(win.removingDevice,removePoints.checked)
    }
    ConfirmAction {id:unsavedDialog;title:"工程尚未保存";buttonText:"放弃修改并关闭";message:win.saveProblem+"。可以取消并到系统设置导出工程。";onAccepted:{win.discardOnClose=true;win.close()}}
    Timer {id:noticeTimer; interval:3500; onTriggered:win.feedback=""}
    component Word: Text {
        color:t.ink; font.family:t.font; font.pixelSize:13
        verticalAlignment:Text.AlignVCenter; elide:Text.ElideRight
    }
    WorkbenchTitleBar {
        id: head
        anchors { top: parent.top; left: parent.left; right: parent.right }
        theme: t
        pageName: win.names[win.section] || ""
        onlineCount:win.onlineCount
        captionButtonsWidth: win.fullScreenActive ? 0 : win.captionButtonsWidth
        fullScreen: win.fullScreenActive
        onToggleFullScreen: win.toggleFullScreen()
        onOpenManual: manualDialog.openForSection(win.section)
        onChooseTheme: key => win.chooseTheme(key)
    }
    Rectangle {
        id:foot
        anchors {left:parent.left; right:parent.right; bottom:parent.bottom}
        height:28; color:t.titlebar
        Rectangle {anchors {top:parent.top;left:parent.left;right:parent.right} height:1;color:t.line}
        RowLayout {
            anchors.fill:parent;anchors.leftMargin:14;anchors.rightMargin:14;spacing:14
            Word {Layout.fillWidth:true;text:win.feedback || win.saveProblem || ("现场工程 · "+(win.configDirty?"正在保存配置":"就绪"));color:win.saveProblem?t.red:win.feedback ? t.accentInk:t.dim;font.pixelSize:12}
            Word {text:"Qt Quick";font.family:t.mono;color:t.dim;font.pixelSize:12}
            Word {text:win.onlineCount+" / "+win.devicesData.length+" 台设备在线";color:t.dim;font.pixelSize:12}
        }
    }
    WorkbenchNavigation {
        id: rail; objectName: "navigationRail"
        anchors { left:parent.left; top:head.bottom; bottom:foot.top }
        theme:t; names:win.names; countFor:key=>win.countFor(key)
        section:win.section; compact:win.compactNavigation; expandedWidth:win.width>=1140 ? 204 : 156
        onNavigate:page=>win.showPage(page)
        onToggleRequested:win.compactNavigation=!win.compactNavigation
    }
    Item {
        anchors {left:rail.right;top:head.bottom;right:parent.right;bottom:foot.top}
        clip:true
        Loader {
            anchors.fill: parent
            active: t.colors.draftingGrid === true
            sourceComponent: DraftingGrid {}
        }
        Image {
            id: backdrop
            objectName: "workspaceBackdrop"
            anchors.fill: parent
            visible: t.hasWallpaper
            source: t.wallpaperUrl(t.colors)
            autoTransform: true
            cache: !t.colors.localWallpaper
            retainWhileLoading: !!t.colors.localWallpaper
            sourceSize.width: 2048
            fillMode: Image.PreserveAspectCrop
            asynchronous: !win.transientPreview
            WallpaperShade { anchors.fill: parent; theme: t }
        }
        Flickable {
            id: workspaceScroll
            objectName: "workspaceScroll"
            anchors.fill: parent
            readonly property int pageMinimumHeight: ({lines: 544, templates: 448, variables: 278, settings: 310, log: 282})[win.section] || 220
            readonly property bool overflow: height < pageMinimumHeight
            contentWidth: width
            contentHeight: Math.max(height, pageMinimumHeight)
            interactive: overflow
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: true
            ScrollBar.vertical: ScrollBar { policy: workspaceScroll.overflow ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff }
            FocusReveal { viewport: workspaceScroll }
            Connections { target: win; function onSectionChanged() { workspaceScroll.contentY = 0 } }
            Item {
                id: pageViewport
                objectName: "pageViewport"
                width: workspaceScroll.width - (workspaceScroll.overflow ? 12 : 0)
                height: workspaceScroll.contentHeight
                property real entranceProgress: 1
                property int direction: 1
                opacity: 0.82 + 0.18 * entranceProgress
                transform: Translate { x: 10 * pageViewport.direction * (1 - pageViewport.entranceProgress) }

                NumberAnimation on entranceProgress {
                    id: pageEntrance
                    running: false
                    from: 0
                    to: 1
                    duration: t.transitionDuration
                    easing.type: Easing.OutCubic
                }

                FieldMonitor {
                    historySeed:win.importedAlarmHistory
                    id:fieldMonitor;anchors.fill:parent;visible:win.section==="mes";theme:t
                    activeWorkspace:win.workspaceReady && win.readableProject && !win.transientPreview
                    historyStore:win.transientPreview?null:win.projectStore
                    submitWrite:(key,value,pulseMs,receipt)=>vars.requestMesWrite(key,value,pulseMs,receipt)
                    requestConnection:id=>win.connection(win.devicesData.findIndex(d=>d.id===id),true)
                    onNotify:(message,level)=>win.showNotice(message,level,"MES 控制")
                    lines:secondary.lineRecords;devices:win.devicesData;rows:vars.variableRows;readingRevision:vars.readingRevision;configuredRows:vars.configuredRows;rowPositions:vars.rowPositions
                    onNavigate:page=>win.showPage(page)
                    onConfigureLineParameters:lineId=>{win.showPage("lines");secondary.openLineParameters(lineId)}
                    onGuideJump:guide=>win.handleGuideJump(guide)
                    onConfigureVariables:deviceId=>win.configureSoloVariables(deviceId)
                    onSoloEdited:(lineId,soloId,binding)=>win.updateSolo(lineId,soloId,binding)
                    onSoloRemoved:(lineId,soloId)=>win.updateSolo(lineId,soloId,null)
                }
                VariablesView {
                    id:vars; anchors.fill:parent; visible:win.section==="variables";theme:t;devices:win.devicesData;deviceIndex:win.selectedDevice
                    onDeviceChosen:index=>win.selectedDevice=index
                    canReturnToSolo:win.returningToSolo
                    returnContextLabel:win.returnContextLabel
                    onReturnToSolo:win.returnToSolo()
                    onReturnToContext:{ const back=win.returnContextPage; win.returnContextPage=""; win.returnContextLabel=""; if(back) win.showPage(back) }
                    onManageDevices:win.showPage("devices")
                    onNotify:message=>win.showNotice(message)
                    onLogged:(message,level)=>win.logOnly(message,level,"轮询")
                    runtime:win.transientPreview ? null : win.runtime
                    templateRecords:secondary.templateRecords
                    fileStore:win.projectStore
                    onConfigurationChanged:win.changed()
                }
                Pages {
                    runtime:win.runtime
                    id:secondary; anchors.fill:parent; visible:win.section!=="variables" && win.section!=="mes"
                    theme:t;devices:win.devicesData;section:win.section
                    activeAlarms:fieldMonitor.workflow.activeAlarms
                    remoteAccess:win.remoteAccess
                    appUpdater:win.appUpdater
                    fileStore:win.projectStore;saveProblem:win.saveProblem;readableProject:win.readableProject;closeAction:win.closeAction
                    variableRows:vars.configuredRows;protocols:win.runtime ? win.runtime.supportedProtocols : []
                    onConnectionRequested:(index,open)=>win.connection(index,open)
                    onRemoveRequested:index=>{win.removingDevice=index;removeDialog.open()}
                    onTransferProject:importing=>{if(importing)importDialog.open();else exportDialog.open()}
                    onImportWeb:webFolder.open()
                    onQuarantineProject:win.quarantineCorruptProject()
                    onChooseCloseAction:action=>win.updateCloseAction(action)
                    commitLineRecords:records=>win.saveLineRecords(records)
                    onLineRecordsChanged:if(!secondary.publishingLines)win.changed()
                    onApplyTemplate:templateId=>{win.showPage("variables");vars.openTemplate(templateId)}
                    onTemplateRecordsChanged:win.changed()
                    onSelectDevice:index=>win.openDevice(index)
                    onUpdateDevices:records=>win.updateDevices(records)
                    onNavigate:page=>win.showPage(page)
                    onOpenDeviceVariables:deviceId=>win.openVariablesFromContext(deviceId, "lines", "返回产线配置")
                    onChooseTheme:key=>win.chooseTheme(key)
                    onNotify:message=>win.showNotice(message)
                }
            }
        }
    }
    // Close-window choice dialog: prevents accidental exit from disconnecting live PLCs or stopping mobile web access.
    WorkbenchPopup {
        id: closeChoiceDialog
        objectName: "closeActionDialog"
        theme: t
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(440, parent ? parent.width - 32 : 440)
        height: closeChoiceCol.implicitHeight + 36
        padding: 18
        modal: true; focus: true; closePolicy: Popup.CloseOnEscape
        background: Rectangle { radius: 8; color: t.surface; border.color: t.borderStrong }
        scrimColor: "#7506090B"
        onAboutToShow: toTrayBtn.forceActiveFocus()
        contentItem: ColumnLayout {
            id: closeChoiceCol; spacing: 12
            RowLayout {
                Layout.fillWidth: true; spacing: 9
                Rectangle {
                    implicitWidth: 30; implicitHeight: 30; radius: 7
                    color: t.accentSoft; border.color: Qt.alpha(t.accentInk, 0.45)
                    Glyph { anchors.centerIn: parent; name: "info"; size: 17; color: t.accentInk }
                }
                BenchText { Layout.fillWidth: true; theme: t; font.pixelSize: 16; font.bold: true; text: "关闭主窗口" }
            }
            BenchText {
                Layout.fillWidth: true; theme: t; wrapMode: Text.WordWrap; elide: Text.ElideNone
                text: win.onlineCount > 0
                    ? "当前有 " + win.onlineCount + " 台设备在线。建议最小化到系统托盘继续在后台运行，避免中断设备通讯与手机浏览器访问。"
                    : "选择最小化到系统托盘可继续在后台保持设备通讯与手机浏览器访问，双击右下角托盘图标可随时恢复。"
            }
            WorkbenchCheckBox {
                id: rememberCloseChoice
                theme: t
                text: "记住我的选择，以后不再提示（可在系统设置更改）"
            }
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                ShellButton { theme: t; text: "取消"; onClicked: closeChoiceDialog.close() }
                Item { Layout.fillWidth: true }
                ShellButton {
                    objectName: "closeChooseExit"
                    theme: t; danger: true; text: "直接退出"
                    onClicked: {
                        if (rememberCloseChoice.checked) win.updateCloseAction("exit")
                        closeChoiceDialog.close()
                        win.requestRealExit()
                    }
                }
                ShellButton {
                    id: toTrayBtn
                    objectName: "closeChooseTray"
                    theme: t; primary: true; text: "最小化到托盘"
                    onClicked: {
                        if (rememberCloseChoice.checked) win.updateCloseAction("tray")
                        closeChoiceDialog.close()
                        win.minimizeToTray()
                    }
                }
            }
        }
    }
    // F1 context-aware interactive user manual
    UserManualDialog {
        id: manualDialog
        theme: t
        onNotify: message => win.showNotice(message, "INF", "使用手册")
    }
    // Floating severity toast (anti-flood deduplication, click "日志" to inspect errors)
    ToastBanner {
        id: toastBanner
        objectName: "toastBanner"
        theme: t
        z: 30
        anchors { right: parent.right; bottom: foot.top; rightMargin: 18; bottomMargin: 14 }
        onOpenLogs: win.showPage("log")
    }
    // Global desktop keyboard shortcuts
    Shortcut { sequence: "F1"; autoRepeat: false; onActivated: manualDialog.opened ? manualDialog.close() : manualDialog.openForSection(win.section) }
    Shortcut { sequence: "Ctrl+1"; onActivated: win.showPage("mes") }
    Shortcut { sequence: "Ctrl+2"; onActivated: win.showPage("lines") }
    Shortcut { sequence: "Ctrl+3"; onActivated: win.showPage("devices") }
    Shortcut { sequence: "Ctrl+4"; onActivated: win.showPage("variables") }
    Shortcut { sequence: "Ctrl+5"; onActivated: win.showPage("templates") }
    Shortcut { sequence: "Ctrl+6"; onActivated: win.showPage("log") }
    Shortcut { sequence: "Ctrl+7"; onActivated: win.showPage("settings") }
    Shortcut { sequence: "Ctrl+S"; onActivated: { if (win.section === "lines" && secondary.hasLineDraft) secondary.saveLineDrafts(); else if (win.persist()) win.showNotice("工程配置已保存", "INF", "保存") } }
    Shortcut { sequence: "Ctrl+F"; onActivated: { if (win.section === "variables") vars.focusSearch(); else secondary.focusSearch() } }
}
