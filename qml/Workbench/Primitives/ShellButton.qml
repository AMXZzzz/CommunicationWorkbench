import QtQuick
import QtQuick.Controls

AbstractButton {
    id: control
    required property var theme
    property string glyph: ""
    property bool primary: false
    property bool selected: false
    property bool danger: false
    property bool warn: false
    property string disabledReason: ""
    implicitHeight: 30
    implicitWidth: label.implicitWidth + (glyph ? 39 : 20)
    hoverEnabled: true
    readonly property bool lightDisabled: !enabled && !theme.dark
    opacity: enabled || lightDisabled ? 1 : 0.48
    Accessible.name: text
    Accessible.description: enabled ? "" : disabledReason
    background: Rectangle {
        radius: control.theme.buttonRadius
        border.width: control.theme.frameWidth
        color: control.lightDisabled ? control.theme.disabledFill
             : control.primary ? control.theme.accent
             : control.danger ? Qt.tint(control.theme.recessed, Qt.alpha(control.theme.red, control.selected ? 0.22 : 0.12))
             : control.warn ? Qt.tint(control.theme.recessed, Qt.alpha(control.theme.amber, control.selected ? 0.22 : 0.13))
             : (control.selected ? control.theme.elevated : control.theme.recessed)
        border.color: control.lightDisabled ? control.theme.line
                    : control.visualFocus ? control.theme.accentInk
                    : control.danger ? Qt.alpha(control.theme.red, control.hovered ? 0.85 : 0.58)
                    : control.warn ? Qt.alpha(control.theme.amber, control.hovered ? 0.85 : 0.62)
                    : control.selected ? control.theme.borderStrong : control.theme.line
        InteractionTint { theme: control.theme; hovered: control.hovered; pressed: control.down }
    }
    contentItem: Item {
        Row {
            anchors.centerIn: parent
            spacing: 5
            Glyph {
                visible: control.glyph !== ""
                anchors.verticalCenter: parent.verticalCenter
                name: control.glyph; size: 14
                color: label.color
            }
            Text {
                id: label
                text: control.text
                font.family: control.theme.font; font.pixelSize: 12
                font.weight: control.primary || control.selected ? Font.DemiBold : Font.Normal
                color: control.lightDisabled ? control.theme.disabledInk : control.primary ? control.theme.accentText : control.danger ? control.theme.red : control.warn ? control.theme.amber : control.selected ? control.theme.ink : control.theme.muted
            }
        }
    }
}
