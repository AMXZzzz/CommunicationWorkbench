pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Layouts
import QtQuick.Controls
import "../Domain/MesObservations.js" as Observations

Rectangle {
    id: card
    property bool canOperate:true
    required property var theme
    required property var alarm
    required property bool historyEntry
    required property bool expanded
    required property double observedAt
    required property string resetHint
    signal toggleDetail()
    signal acknowledge()
    signal requestReset()
    readonly property bool critical: alarm.severity === "alarm"
    readonly property bool warning: alarm.severity === "warning"
    readonly property color signalColor: critical ? theme.red : warning ? theme.amber : theme.accentInk
    readonly property string source: [alarm.lineName, alarm.stationName, alarm.device].filter(Boolean).join("  /  ")
    readonly property string elapsed: Observations.duration(Math.max(0, (alarm.endedAt || observedAt) - (alarm.raisedAt || observedAt)))
    function stamp(ms) { return ms ? Qt.formatDateTime(new Date(ms), "yyyy-MM-dd hh:mm:ss") : "—" }
    width: 400; implicitHeight: body.implicitHeight + 24
    radius: 7; color: theme.recessed; border.color: theme.line
    Rectangle { x: 1; y: 9; width: 3; height: parent.height - 18; radius: 1; color: card.historyEntry ? card.theme.borderStrong : card.signalColor }
    component Label: BenchText {
        theme: card.theme
        Layout.fillWidth: true
        elide: Text.ElideNone; wrapMode: Text.Wrap
    }
    component Fact: RowLayout {
        id: fact
        required property string caption
        required property string value
        visible: value.length > 0
        Layout.fillWidth: true; spacing: 8
        Label { Layout.fillWidth: false; Layout.preferredWidth: 64; Layout.alignment: Qt.AlignTop; secondary: true; text: fact.caption }
        Label { text: fact.value }
    }
    component Btn: ShellButton { theme: card.theme }
    ColumnLayout {
        id: body
        x: 14; y: 12; width: parent.width - 28; spacing: 7
        RowLayout {
            Layout.fillWidth: true
            Rectangle {
                implicitWidth: severity.implicitWidth + 14; implicitHeight: 22; radius: 4
                color: card.critical ? card.theme.redSoft : card.warning ? card.theme.amberSoft : card.theme.accentSoft
                Label { id: severity; anchors.centerIn: parent; font.pixelSize: 12; font.bold: true
                    text: card.critical ? "严重" : card.warning ? "预警" : "提示"; color: card.signalColor }
            }
            Label { code: true; secondary: true; text: card.alarm.code || "" }
            BenchText { theme: card.theme; secondary: true; color: card.historyEntry || card.alarm.ackedAt ? card.theme.muted : card.signalColor
                text: card.historyEntry ? (card.alarm.reason || "已结束") : card.alarm.ackedAt ? "已确认" : "待确认" }
        }
        Label { text: card.alarm.name || ""; font.pixelSize: 16; font.bold: true }
        Label { secondary: true; text: card.source }
        Fact { caption: "处理建议"; value: card.alarm.advice || "" }
        Label { secondary: true; text: "发生 " + card.stamp(card.alarm.raisedAt) + "    持续 " + card.elapsed }
        Label { visible: card.alarm.waiting === true && !card.historyEntry; color: card.theme.amber; text: "采样中断，等待新读值" }
        ColumnLayout {
            Layout.fillWidth: true; visible: card.expanded; spacing: 5
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: card.theme.line }
            Fact { caption: "通讯端点"; value: card.alarm.endpoint || "" }
            Fact { caption: "触发点位"; value: card.alarm.extension ? "" : [card.alarm.variable, card.alarm.address].filter(Boolean).join(" · ") }
            Fact { caption: "触发条件"; value: card.alarm.condition || "" }
            Fact { caption: card.alarm.waiting || card.historyEntry ? "记录读值" : "当前读值"; value: String(card.alarm.value ?? "") }
            Fact { caption: "确认时间"; value: card.alarm.ackedAt ? card.stamp(card.alarm.ackedAt) : "" }
            Fact { caption: "结束时间"; value: card.alarm.endedAt ? card.stamp(card.alarm.endedAt) : "" }
            Fact { caption: "记录来源"; value: card.alarm.source || "" }
        }
        RowLayout {
            Layout.fillWidth: true
            Btn { objectName: "alarmDetails"; text: card.expanded ? "收起详情" : "详情"; onClicked: card.toggleDetail() }
            Item { Layout.fillWidth: true }
            Btn { objectName: "alarmAck"; visible: card.canOperate && !card.historyEntry && !card.alarm.ackedAt; text: "确认报警"; onClicked: card.acknowledge() }
            Btn { objectName: "alarmReset"; visible: card.canOperate && !card.historyEntry && !!card.alarm.lineId; enabled: !card.resetHint
                text: card.alarm.stationId ? "工站复位" : "整线复位"; onClicked: card.requestReset() }
        }
        Label { visible: !card.historyEntry && card.expanded && !!card.resetHint; secondary: true; text: card.resetHint }
    }
}
