import QtQuick
import QtQuick.Controls

TextField {
    required property var theme
    property bool secret: false
    implicitHeight: 38
    maximumLength: secret ? 256 : 32
    selectByMouse: true
    leftPadding: 12
    echoMode: secret ? TextInput.Password : TextInput.Normal
    color: theme.ink
    font.family: theme.font
    font.pixelSize: 14
    placeholderTextColor: theme.dim
    background: Rectangle {
        color: parent.theme.recessed
        radius: 6
        border.color: parent.activeFocus ? parent.theme.accentInk : parent.theme.borderStrong
    }
}
