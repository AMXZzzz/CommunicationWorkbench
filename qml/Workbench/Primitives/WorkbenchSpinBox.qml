pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

SpinBox {
    id: control
    required property var theme
    implicitWidth: 92; implicitHeight: 30
    hoverEnabled: true
    font.family: theme.mono; font.pixelSize: 12
    palette.text: enabled ? theme.ink : theme.muted
    palette.highlight: theme.accent
    palette.highlightedText: theme.accentText
    background: Rectangle {
        radius: control.theme.buttonRadius; color: control.theme.recessed
        border.color: control.activeFocus ? control.theme.accent : control.theme.line
        border.width: control.theme.frameWidth
    }
    component Step: Rectangle {
        required property bool increase
        implicitWidth: 24; height: control.height - 4
        x: increase !== control.mirrored ? control.width - width - 2 : 2
        y: 2; radius: Math.max(0, control.theme.buttonRadius - 2)
        color: control.theme.elevated
        opacity: enabled ? 1 : 0.5
        InteractionTint { theme: control.theme; hovered: parent.increase ? control.up.hovered : control.down.hovered; pressed: parent.increase ? control.up.pressed : control.down.pressed }
        Text { anchors.centerIn: parent; text: parent.increase ? "+" : "−"; font: control.font; color: control.theme.ink }
    }
    down.indicator: Step { increase: false }
    up.indicator: Step { increase: true }
}
