import QtQuick
import QtQuick.Controls

TextField {
    id: input
    required property var theme
    implicitHeight: 32
    leftPadding: 10
    rightPadding: 10
    font.family: theme.font
    font.pixelSize: 12
    color: theme.ink
    placeholderTextColor: theme.muted
    selectionColor: theme.accent
    selectedTextColor: theme.accentText
    selectByMouse: true
    background: Rectangle {
        color: input.theme.recessed
        radius: input.theme.colors.corner ?? 6
        border.width: input.theme.frameWidth
        border.color: input.activeFocus ? input.theme.accent : input.theme.line
    }
}
