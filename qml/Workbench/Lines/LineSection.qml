pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts

Rectangle {
    required property var theme
    readonly property int inset: 14
    default property alias content: body.data
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    implicitHeight: body.implicitHeight + 24
    radius: theme.panelRadius
    color: theme.surface
    border.color: theme.line

    ColumnLayout {
        id: body
        x: parent.inset; y: 12; width: parent.width - 2 * parent.inset
        spacing: 12
    }
}
