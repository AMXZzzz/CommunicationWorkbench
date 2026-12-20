pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/MesObservations.js" as Observations

Drawer {
    id: drawer
    property bool canOperate:true
    required property var theme
    required property Item viewport
    edge: Qt.RightEdge
    dragMargin: 0
    dim: false
    enter: Transition { NumberAnimation { duration: drawer.theme.motionEnabled ? 230 : 0; easing.type: Easing.OutCubic } }
    exit: Transition { NumberAnimation { duration: drawer.theme.motionEnabled ? 165 : 0; easing.type: Easing.InQuad } }
    required property var workflow
    property bool past: false
    property string detail: ""
    signal resetRequested(string lineId, string stationId, string occurrence)

    readonly property var active: workflow.activeAlarms
    readonly property int unacked: active.filter(a => !a.ackedAt).length
    readonly property int critical: active.filter(a => a.severity === "alarm").length
    readonly property int warnings: active.filter(a => a.severity === "warning").length
    readonly property string singleLine: active.length && active.every(a => a.lineId === active[0].lineId) ? active[0].lineId : ""
    readonly property string resetHint: !active.length ? "当前没有活动报警"
        : active.some(a => !a.lineId) ? "未关联产线的报警由来源工程解除，产线报警请分别处理"
        : !singleLine ? "多条产线有报警，请分别复位"
        : workflow.resetBlockReason(singleLine, "") || ("复位对象 · " + active[0].lineName)
    readonly property var records: new Map((past ? workflow.history : active).map(a => [entryId(a), a]))
    property var keys: []
    function entryId(a) { return Observations.occurrenceId(a) }
    function rank(a) { return a.severity === "alarm" ? 0 : a.severity === "warning" ? 1 : 2 }
    function syncKeys() {
        const entries = Array.from(records.values())
        if (!past) entries.sort((a,b) => rank(a) - rank(b) || b.raisedAt - a.raisedAt)
        const next = entries.map(entryId)
        // Keep delegates, keyboard focus and scroll position when only readings change.
        if (next.length !== keys.length || next.some((key,i) => key !== keys[i])) keys = next
        if (detail && !records.has(detail)) detail = ""
    }
    onRecordsChanged: syncKeys()
    function showAlarm(alarm) {
        past = !alarm && !active.length
        detail = alarm ? entryId(alarm) : ""
        open()
        Qt.callLater(function() {
            if (detail) list.positionViewAtIndex(keys.indexOf(detail), ListView.Beginning)
            else list.positionViewAtBeginning()
        })
    }
    component Label: BenchText { theme: drawer.theme }
    component Btn: ShellButton { theme: drawer.theme }
    parent: Overlay.overlay
    width: Math.min(500, viewport.width)
    height: viewport.height
    onAboutToShow: y = viewport.mapToItem(parent, 0, 0).y
    padding: 0
    focus: true
    modal: false
    closePolicy: Popup.CloseOnEscape
    background: Rectangle { color: drawer.theme.surface; border.color: drawer.theme.borderStrong }
    contentItem: ColumnLayout {
        spacing: 0
        ColumnLayout {
            Layout.fillWidth: true
            Layout.margins: 16
            spacing: 6
            RowLayout {
                Layout.fillWidth: true
                Rectangle {
                    implicitWidth: 32; implicitHeight: 32; radius: 8
                    color: drawer.critical ? drawer.theme.redSoft : drawer.warnings ? drawer.theme.amberSoft : drawer.theme.elevated
                    Label { anchors.centerIn: parent; text: "!"; font.bold: true; font.pixelSize: 20
                        color: drawer.critical ? drawer.theme.red : drawer.warnings ? drawer.theme.amber : drawer.theme.muted }
                }
                Label { Layout.fillWidth: true; text: "报警中心"; font.bold: true; font.pixelSize: 19 }
                Btn { text: "关闭"; onClicked: drawer.close() }
            }
            Label { Layout.fillWidth: true; secondary: true
                text: "严重 " + drawer.critical + "    预警 " + drawer.warnings
                    + (drawer.active.length > drawer.critical + drawer.warnings ? "    提示 " + (drawer.active.length - drawer.critical - drawer.warnings) : "")
                    + "    待确认 " + drawer.unacked }
        }
        RowLayout {
            Layout.leftMargin: 16; Layout.rightMargin: 16; Layout.bottomMargin: 10; spacing: 6
            Btn { text: "活动报警 " + drawer.active.length; selected: !drawer.past
                onClicked: { drawer.detail = ""; drawer.past = false } }
            Btn { objectName: "alarmHistoryTab"; text: "恢复记录 " + drawer.workflow.history.length; selected: drawer.past
                onClicked: { drawer.detail = ""; drawer.past = true } }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: drawer.theme.line }
        ListView {
            id: list
            objectName: "alarmList"
            Layout.fillWidth: true; Layout.fillHeight: true
            leftMargin: 12; rightMargin: 12; topMargin: 12; bottomMargin: 12
            spacing: 8; clip: true; boundsBehavior: Flickable.StopAtBounds
            model: drawer.keys
            ScrollBar.vertical: ScrollBar {}
            Label { anchors.centerIn: parent; visible: !list.count; secondary: true
                text: drawer.past ? "暂无恢复记录" : "当前没有活动报警" }
            delegate: MesAlarmCard {
                canOperate:drawer.canOperate
                required property string modelData
                width: list.width - list.leftMargin - list.rightMargin
                theme: drawer.theme
                alarm: drawer.records.get(modelData) || ({})
                historyEntry: drawer.past
                expanded: drawer.detail === modelData
                observedAt: drawer.workflow.downtime[alarm.lineId]?.at || Date.now()
                resetHint: drawer.past || !alarm.lineId ? "" : drawer.workflow.resetBlockReason(alarm.lineId, alarm.stationId)
                onToggleDetail: drawer.detail = expanded ? "" : modelData
                onAcknowledge: if(drawer.canOperate)drawer.workflow.acknowledge(alarm.key,alarm.raisedAt)
                onRequestReset: drawer.resetRequested(alarm.lineId, alarm.stationId, modelData)
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: drawer.theme.line }
        ColumnLayout {
            visible: drawer.canOperate && !drawer.past
            Layout.fillWidth: true; Layout.margins: 12; spacing: 7
            Label { Layout.fillWidth: true; text: drawer.resetHint; secondary: true }
            RowLayout {
                Layout.fillWidth: true
                Btn { text: "全部确认"; enabled: drawer.unacked > 0; onClicked: drawer.workflow.acknowledge("") }
                Item { Layout.fillWidth: true }
                Btn { objectName: "alarmLineReset"; text: "整线复位"; primary: true
                    enabled: !!drawer.singleLine && !drawer.workflow.resetBlockReason(drawer.singleLine, "")
                    onClicked: drawer.resetRequested(drawer.singleLine, "", "") }
            }
        }
    }
}
