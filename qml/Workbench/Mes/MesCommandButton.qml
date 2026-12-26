import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls

AbstractButton {
    id: button
    required property var theme
    required property string command
    property bool held: false
    property string scopeName: ""
    property string disabledReason: ""
    readonly property color tone: !enabled && !held ? (theme.dark ? theme.dim : theme.disabledInk)
        : command === "start" ? theme.okInk : command === "stop" ? theme.red : theme.amber
    implicitHeight: 29
    implicitWidth: content.implicitWidth + 16
    hoverEnabled: true
    opacity: enabled || held || !theme.dark ? 1 : 0.76
    Accessible.name: [scopeName, text].filter(Boolean).join(" ")
    Accessible.description: enabled ? "" : disabledReason
    background: Rectangle {
        radius: button.theme.buttonRadius
        color: button.held ? button.tone : !button.enabled && !button.theme.dark ? button.theme.disabledFill
             : Qt.tint(button.theme.recessed, Qt.alpha(button.tone, button.down ? 0.25 : button.hovered ? 0.17 : 0.075))
        border.color: button.visualFocus ? button.theme.ink : Qt.alpha(button.tone, button.hovered || button.held ? 1 : button.enabled ? .55 : .32)
        border.width: button.visualFocus ? 2 : button.theme.frameWidth
        Behavior on color { enabled: button.theme.motionEnabled; ColorAnimation { duration: button.theme.feedbackDuration } }
    }
    contentItem: Item {
        implicitWidth: content.implicitWidth
        Row {
            id: content
            anchors.centerIn: parent
            spacing: 4
            Glyph {
                anchors.verticalCenter: parent.verticalCenter
                name: button.command === "reset" ? "refresh" : button.command
                color: label.color
                size: 13
            }
            BenchText {
                id: label
                theme: button.theme
                text: button.text
                color: button.held ? button.theme.onSignal : button.tone
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }
    }
}
