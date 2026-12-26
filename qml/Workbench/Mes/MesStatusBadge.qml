pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives

Rectangle {
    id: pill
    required property var theme
    required property string labelName
    required property string text
    required property color ink
    property color dotInk: ink
    property bool running: false
    property bool compact: false

    implicitWidth: label.implicitWidth + (compact ? 23 : 28)
    implicitHeight: compact ? 19 : 25
    radius: compact ? 9 : 6
    color: compact ? theme.recessed : Qt.alpha(ink, .09)
    border.color: compact ? theme.line : Qt.alpha(ink, .4)
    Rectangle {
        anchors.left: parent.left
        anchors.leftMargin: pill.compact ? 6 : 9
        anchors.verticalCenter: parent.verticalCenter
        width: 6; height: 6; radius: 3
        color: pill.dotInk
        Rectangle {
            visible: pill.running
            anchors.centerIn: parent
            width: 12; height: 12; radius: 6
            color: Qt.alpha(pill.dotInk, .14)
        }
    }
    BenchText {
        id: label
        objectName: pill.labelName
        anchors.right: parent.right
        anchors.rightMargin: pill.compact ? 6 : 8
        anchors.verticalCenter: parent.verticalCenter
        theme: pill.theme
        text: pill.text
        color: pill.ink
        code: pill.compact
        font.bold: !pill.compact
        font.pixelSize: pill.compact ? 10 : 12
    }
}
