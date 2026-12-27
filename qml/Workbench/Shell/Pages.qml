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

Item {
    id: root
    property var remoteAccess: null
    property bool canConfigure:true
    property bool canOperate:true
    property var appUpdater: null
    required property var theme
    property var devices: []
    property var activeAlarms: []
    property var variableRows: []
    property var fileStore: null
    property var protocols: []
    property var runtime: null
    property string saveProblem: ""
    property bool readableProject: true
    property string closeAction: "ask"
    property string section: "devices"
    function openLine(lineId) {
        const index=lines.lines.findIndex(line=>line.id===lineId)
        if(index>=0)lines.changeLine(index)
    }
    property alias lineRecords: lines.lines
    required property var workspace
    Connections {
        target:root.workspace
        function onLineRecordsChanged(){lines.setPublishedLines(root.workspace.lineRecords)}
    }
    readonly property bool hasLineDraft: Object.keys(lines.working).length>0
    property alias templateRecords: templates.records
    readonly property int lineCount: lines.lineCount
    readonly property int templateCount: templates.count
    readonly property int issueCount: logs.issueCount
    signal selectDevice(int index)
    signal navigate(string page)
    signal chooseTheme(string key)
    signal notify(string message)
    signal removeRequested(int index)
    signal transferProject(bool importing)
    signal importWeb()
    signal quarantineProject()
    signal chooseCloseAction(string action)
    signal openTasks()
    signal applyTemplate(string templateId)
    signal openDeviceVariables(string deviceId)
    function updateSolos(lineId, bindings) { return lines.updateSolos(lineId, bindings) }
    function focusLineMissingPoint(lineId, stationId, role) { lines.focusMissingPoint(lineId, stationId, role) }
    function locateDevice(id) { devicePage.locateDevice(id) }
    function saveLineDrafts() { if (hasLineDraft) lines.save() }
    function focusSearch() {
        if (section === "log") logs.focusSearch()
        else if (section === "devices") devicePage.focusSearch()
    }
    function resetWorkspace() {
        lines.working = ({})
        lines.baselines = ({})
        lines.selectedStationId = ""
        lines.selectedLine = 0
        templates.selected = 0
        logs.resetFilters()
    }
    DevicePage {
        id:devicePage;canConfigure:root.canConfigure;canOperate:root.canOperate; anchors.fill:parent; visible:root.section==="devices"; theme:root.theme; devices:root.devices
        protocols:root.protocols;runtime:root.runtime;fileStore:root.fileStore
        onConnectionRequested:(indices,online)=>{if(root.canOperate)root.workspace.connections(indices,online)}
        onRemoveRequested:index=>root.removeRequested(index)
        onSelectDevice:index=>root.selectDevice(index)
        commitRecords:records=>root.canConfigure?root.workspace.updateDevices(records):"需要工程师权限"
        onNotify:message=>root.notify(message)
    }
    LinePage {
        id:lines; anchors.fill:parent; visible:root.canConfigure && root.section==="lines"; theme:root.theme
        commitRecords:records=>root.canConfigure?root.workspace.saveLineRecords(records):"需要工程师权限"
        activeAlarms:root.activeAlarms
        devices:root.devices;variableRows:root.variableRows;fileStore:root.fileStore
        onNavigate:page=>root.navigate(page)
        onNotify:message=>root.notify(message)
        onOpenDeviceVariables:deviceId=>root.openDeviceVariables(deviceId)
    }
    TemplatePage {
        records:root.workspace.templateRecords;commitRecords:records=>root.canConfigure?root.workspace.saveTemplates(records):"需要工程师权限"
        id:templates; anchors.fill:parent; visible:root.canConfigure && root.section==="templates"; theme:root.theme;fileStore:root.fileStore
        variableRows:root.variableRows;projectPath:root.fileStore?root.fileStore.filePath:""
        onApplyTemplate:templateId=>root.applyTemplate(templateId)
        onNotify:message=>root.notify(message)
    }
    LogPage {id:logs;canConfigure:root.canConfigure;logModel:root.workspace.logs; anchors.fill:parent; visible:root.section==="log"; theme:root.theme;fileStore:root.fileStore;onNotify:message=>root.notify(message)}
    SettingsPage {
        trends:root.fileStore?.trends||null
        onHistorySaved:message=>root.workspace.journal?.record(null,"历史设置",message)
        remoteAccess:root.remoteAccess
        appUpdater:root.appUpdater
        anchors.fill:parent; visible:root.canConfigure && root.section==="settings"; theme:root.theme
        pluginProblems:root.runtime?.pluginProblems||[]
        onlineCount:root.devices.filter(d=>d.online).length
        projectPath:root.fileStore ? root.fileStore.filePath : ""
        logDirectory:root.fileStore ? root.fileStore.logDirectory : ""
        backupDirectory:root.fileStore ? root.fileStore.backupDirectory : ""
        saveProblem:root.saveProblem
        readableProject:root.readableProject
        closeAction:root.closeAction
        onTransferProject:importing=>root.transferProject(importing)
        onImportWeb:root.importWeb()
        onQuarantineProject:root.quarantineProject()
        onChooseCloseAction:action=>root.chooseCloseAction(action)
        onOpenTasks:root.openTasks()
        onChooseTheme:key=>root.chooseTheme(key)
        onNavigate:page=>root.navigate(page)
        onNotify:(msg,lvl)=>root.notify(msg)
    }
}
