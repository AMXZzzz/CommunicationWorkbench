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
    function openLineParameters(lineId) {
        lines.openParameters(lineId)
    }
    property alias lineRecords: lines.lines
    property var commitLineRecords:null
    readonly property bool publishingLines:lines.internalChange
    readonly property bool hasLineDraft: Object.keys(lines.working).length>0
    property alias templateRecords: templates.records
    readonly property int lineCount: lines.lineCount
    readonly property int templateCount: templates.count
    readonly property int issueCount: logs.issueCount
    signal selectDevice(int index)
    signal updateDevices(var records)
    signal navigate(string page)
    signal chooseTheme(string key)
    signal notify(string message)
    signal connectionRequested(int index, bool online)
    signal removeRequested(int index)
    signal transferProject(bool importing)
    signal importWeb()
    signal quarantineProject()
    signal chooseCloseAction(string action)
    signal applyTemplate(string templateId)
    signal openDeviceVariables(string deviceId)
    function record(message, level, source) { logs.record(message, level, source) }
    function updateSolos(lineId, bindings) { return lines.updateSolos(lineId, bindings) }
    function setPublishedLines(records) { lines.setPublishedLines(records) }
    function focusLineMissingPoint(lineId, stationId, role) { lines.focusMissingPoint(lineId, stationId, role) }
    function saveLineDrafts() { if (hasLineDraft) lines.save() }
    function focusSearch() {
        if (section === "log") logs.focusSearch()
        else if (section === "devices") devicePage.focusSearch()
    }
    function resetWorkspace(lineRecords, templateRecords) {
        lines.working = ({})
        lines.baselines = ({})
        lines.selectedStationId = ""
        lines.selectedLine = 0
        lines.lines = lineRecords
        templates.selected = 0
        templates.records = templateRecords
        logs.reset([])
    }
    function copyLogs() { return logs.entries.slice() }
    readonly property int logSequence:logs.sequence
    function clearLogs(){logs.clearLogs()}

    DevicePage {
        id:devicePage; anchors.fill:parent; visible:root.section==="devices"; theme:root.theme; devices:root.devices
        protocols:root.protocols;runtime:root.runtime;fileStore:root.fileStore
        onConnectionRequested:(index,online)=>root.connectionRequested(index,online)
        onRemoveRequested:index=>root.removeRequested(index)
        onSelectDevice:index=>root.selectDevice(index)
        onUpdateDevices:records=>root.updateDevices(records)
        onNotify:message=>root.notify(message)
    }
    LinePage {
        id:lines; anchors.fill:parent; visible:root.section==="lines"; theme:root.theme
        commitRecords:root.commitLineRecords
        activeAlarms:root.activeAlarms
        devices:root.devices;variableRows:root.variableRows;fileStore:root.fileStore
        onNavigate:page=>root.navigate(page)
        onNotify:message=>root.notify(message)
        onOpenDeviceVariables:deviceId=>root.openDeviceVariables(deviceId)
    }
    TemplatePage {
        id:templates; anchors.fill:parent; visible:root.section==="templates"; theme:root.theme;fileStore:root.fileStore
        variableRows:root.variableRows;projectPath:root.fileStore?root.fileStore.filePath:""
        onApplyTemplate:templateId=>root.applyTemplate(templateId)
        onNotify:message=>root.notify(message)
    }
    LogPage {id:logs; anchors.fill:parent; visible:root.section==="log"; theme:root.theme;fileStore:root.fileStore;onNotify:message=>root.notify(message)}
    SettingsPage {
        remoteAccess:root.remoteAccess
        appUpdater:root.appUpdater
        anchors.fill:parent; visible:root.section==="settings"; theme:root.theme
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
        onChooseTheme:key=>root.chooseTheme(key)
        onNavigate:page=>root.navigate(page)
        onNotify:(msg,lvl)=>root.notify(msg)
    }
}
