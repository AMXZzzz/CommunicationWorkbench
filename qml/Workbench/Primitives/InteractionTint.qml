import QtQuick

// Draw feedback on the background so the label and the hit target stay still.
Rectangle {
    id: tint
    required property var theme
    required property bool hovered
    property bool pressed: false
    anchors.fill: parent
    anchors.margins: 1
    radius: Math.max(0, parent.radius - 1)
    color: theme.ink
    opacity: pressed ? 0.13 : hovered ? 0.055 : 0
    Behavior on opacity {
        enabled: tint.theme.motionEnabled
        NumberAnimation { duration: tint.pressed ? 55 : tint.theme.feedbackDuration; easing.type: Easing.OutQuad }
    }
}
