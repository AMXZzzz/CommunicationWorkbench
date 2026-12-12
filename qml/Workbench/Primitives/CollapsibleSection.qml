import QtQuick

Item {
    id: section
    required property var theme
    required property bool expanded
    required property real contentExtent
    property real progress: expanded ? 1 : 0
    readonly property real reveal: theme.motionEnabled ? progress : (expanded ? 1 : 0)
    implicitHeight: Math.round(contentExtent * reveal)
    visible: expanded || reveal > 0
    enabled: expanded
    clip: true
    Behavior on progress {
        enabled: section.theme.motionEnabled
        NumberAnimation { duration: section.theme.transitionDuration; easing.type: Easing.OutCubic }
    }
}
