import QtQuick
import QtQuick.Layouts

Rectangle {
    id: root
    required property var theme
    required property string title
    default property alias controls: content.actions
    implicitHeight: 50
    color: theme.surface
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.theme.line }
    ActionStrip {
        id: content
        anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 8
        BenchText { theme: root.theme; text: root.title; font.family: root.theme.headingFont; font.pixelSize: 15; font.bold: true; Layout.rightMargin: 4 }
    }
}
