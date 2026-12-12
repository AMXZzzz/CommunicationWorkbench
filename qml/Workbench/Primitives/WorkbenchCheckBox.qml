import QtQuick
import QtQuick.Controls

CheckBox {
    id: control
    required property var theme
    padding: 3
    spacing: 7
    implicitHeight: Math.max(28, implicitContentHeight + topPadding + bottomPadding)
    hoverEnabled: true
    font.family: theme.font
    font.pixelSize: 12
    palette.windowText: enabled ? theme.ink : theme.muted
    indicator: Rectangle {
        implicitWidth: 17; implicitHeight: 17
        x: !control.text ? (control.width - width) / 2
            : control.mirrored ? control.width - width - control.rightPadding : control.leftPadding
        y: (control.height - height) / 2
        radius: Math.min(4, control.theme.buttonRadius)
        color: control.checkState === Qt.Unchecked ? control.theme.recessed : control.theme.accent
        border.width: control.visualFocus ? 2 : control.theme.frameWidth
        border.color: control.visualFocus || control.hovered ? control.theme.accentInk : control.theme.borderStrong
        opacity: control.enabled ? 1 : 0.5
        Behavior on color { enabled: control.theme.motionEnabled; ColorAnimation { duration: control.theme.feedbackDuration } }
        Glyph {
            name: "check"; size: 14; anchors.centerIn: parent; color: control.theme.accentText
            opacity: control.checkState === Qt.Checked ? 1 : 0
            Behavior on opacity { enabled: control.theme.motionEnabled; NumberAnimation { duration: control.theme.feedbackDuration } }
        }
        Rectangle { visible: control.checkState === Qt.PartiallyChecked; width: 9; height: 2; anchors.centerIn: parent; color: control.theme.accentText }
    }
}
