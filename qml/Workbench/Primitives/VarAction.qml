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
    readonly property bool lightDisabled: !enabled && !theme.dark
    opacity: enabled || lightDisabled ? 1 : 0.48
    font.family: theme.font
    font.pixelSize: 12
    contentItem: Text {
        text: button.text
        font: button.font
        color: button.lightDisabled ? button.theme.disabledInk : button.primary ? button.theme.accentText : button.textInk
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
    background: Rectangle {
        radius: button.theme.colors.corner ?? 6
        border.width: button.theme.frameWidth
        color: button.lightDisabled && !button.plain ? button.theme.disabledFill : button.primary ? button.theme.accent : button.plain ? "transparent" : button.theme.surface
        InteractionTint { theme: button.theme; hovered: button.hovered; pressed: button.down }
        border.color: button.activeFocus ? button.theme.accent : button.plain || (button.primary && !button.lightDisabled) ? "transparent" : button.theme.line
    }
}
