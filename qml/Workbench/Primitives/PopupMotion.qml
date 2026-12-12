import QtQuick
import QtQuick.Templates as T

QtObject {
    id: motion
    required property T.Popup surface
    required property bool animate
    property bool compact: false
    property real progress: 0

    // Both transitions start at the current progress so reversing a popup is continuous.
    property Binding enterBinding: Binding {
        target: motion.surface; property: "enter"
        value: Transition {
            NumberAnimation { target: motion; property: "progress"; to: 1
                duration: motion.animate ? (motion.compact ? 125 : 190) : 0; easing.type: Easing.OutCubic }
        }
    }
    property Binding exitBinding: Binding {
        target: motion.surface; property: "exit"
        value: Transition {
            id: leaving
            NumberAnimation { target: motion; property: "progress"; to: 0
                duration: motion.animate ? (motion.compact ? 85 : 125) : 0; easing.type: Easing.InQuad }
        }
    }
    property Binding fade: Binding {
        target: motion.surface; property: "opacity"; value: motion.animate ? motion.progress : 1
    }
    property Binding zoom: Binding {
        target: motion.surface; property: "scale"
        value: motion.animate ? 1 - (motion.compact ? 0.028 : 0.055) * (1 - motion.progress) : 1
    }
    property Binding blockRepeat: Binding {
        target: motion.surface; property: "enabled"; value: false; when: leaving.running
    }
}
