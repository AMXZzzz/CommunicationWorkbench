import QtQuick
import QtQuick.Controls

Button {
    id: button
    required property var theme
    property bool primary: false
    property bool danger: false
    property bool plain: false
    property color textInk: danger ? theme.red : theme.ink
    property int pad: 12
    implicitHeight: 32
    implicitWidth: contentItem.implicitWidth + 2 * pad
    horizontalPadding: pad
    verticalPadding: 3
    hoverEnabled: true
    opacity: enabled ? 1 : 0.48
    font.family: theme.font
    font.pixelSize: 12
    contentItem: Text {
        text: button.text
        font: button.font
        color: button.primary ? button.theme.accentText : button.textInk
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
    background: Rectangle {
        radius: button.theme.colors.corner ?? 6
        border.width: button.theme.frameWidth
        color: button.primary ? button.theme.accent : button.plain ? "transparent" : button.theme.surface
        InteractionTint { theme: button.theme; hovered: button.hovered; pressed: button.down }
        border.color: button.activeFocus ? button.theme.accent : button.primary || button.plain ? "transparent" : button.theme.line
    }
}
