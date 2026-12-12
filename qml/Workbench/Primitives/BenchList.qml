pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

BenchPanel {
    id: root
    required property string heading
    required property var entries
    property int selectedIndex: 0
    property bool compact: false
    signal picked(int index)
    implicitHeight: compact ? 38 : 0
    RowLayout {
        visible: root.compact
        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 6
        BenchText { theme: root.theme; secondary: true; text: root.heading }
        WorkbenchComboBox {
            objectName: "compactScopePicker"
            theme: root.theme; Accessible.name: root.heading
            Layout.fillWidth: true; model: root.entries; textRole: "name"; currentIndex: root.selectedIndex
            onActivated: index => root.picked(index)
        }
    }
    ColumnLayout {
        visible: !root.compact
        anchors.fill: parent; anchors.margins: 1; spacing: 0
        Rectangle {
            Layout.fillWidth: true; implicitHeight: 40; color: root.theme.elevated
            RowLayout {
                anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 12
                BenchText { theme: root.theme; text: root.heading; font.bold: true; Layout.fillWidth: true }
                BenchText { theme: root.theme; secondary: true; code: true; text: root.entries.length }
            }
        }
        ListView {
            Layout.fillWidth: true; Layout.fillHeight: true; clip: true; model: root.entries
            ScrollBar.vertical: ScrollBar {}
            delegate: AbstractButton {
                id: entry
                required property var modelData
                required property int index
                width: ListView.view.width; height: 62; hoverEnabled: true
                Accessible.name: modelData.name
                onClicked: root.picked(index)
                background: Rectangle {
                    color: root.selectedIndex === entry.index ? root.theme.accentSoft : entry.hovered ? root.theme.elevated : root.theme.surface
                    Rectangle { visible: root.selectedIndex === entry.index; width: 3; height: parent.height; color: root.theme.accent }
                    Rectangle { anchors.bottom: parent.bottom; height: 1; width: parent.width; color: root.theme.line }
                }
                contentItem: ColumnLayout {
                    anchors.fill: parent; anchors.margins: 12; spacing: 2
                    BenchText { theme: root.theme; text: entry.modelData.name; font.weight: Font.DemiBold; Layout.fillWidth: true }
                    RowLayout {
                        Layout.fillWidth: true; spacing: 5
                        readonly property string toneKey: entry.modelData.tone || ""
                        readonly property color subTone: toneKey === "ok" ? root.theme.okInk
                                                       : toneKey === "info" ? root.theme.accentInk
                                                       : toneKey === "warn" ? root.theme.amber
                                                       : toneKey === "err" ? root.theme.red
                                                       : root.theme.muted
                        Rectangle { visible: parent.toneKey !== ""; implicitWidth: 6; implicitHeight: 6; radius: 3; color: parent.subTone }
                        BenchText { theme: root.theme; text: entry.modelData.sub; secondary: parent.toneKey === ""; color: parent.subTone; Layout.fillWidth: true }
                    }
                }
            }
        }
    }
}
