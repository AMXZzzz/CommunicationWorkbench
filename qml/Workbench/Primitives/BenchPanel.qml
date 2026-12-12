import QtQuick

Rectangle {
    required property var theme
    color: theme.workspacePanel
    border.color: theme.line
    border.width: theme.frameWidth
    radius: theme.panelRadius
    clip: true
}
