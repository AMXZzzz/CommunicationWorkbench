pragma ComponentBehavior: Bound
import QtQuick

// Keep the fades on the viewport, outside the moving content and its hit targets.
Item {
    id: hints
    required property Flickable viewport
    required property color shade
    property bool horizontal: false
    parent: viewport
    anchors.fill: parent
    enabled: false
    z: 1
    visible: horizontal ? viewport.contentWidth > width : viewport.contentHeight > height

    component Edge: Rectangle {
        id: edge
        required property bool leading
        width: hints.horizontal ? Math.min(30, hints.width / 2) : hints.width
        height: hints.horizontal ? hints.height : Math.min(18, hints.height / 2)
        x: leading ? 0 : hints.width - width
        y: leading ? 0 : hints.height - height
        gradient: Gradient {
            orientation: hints.horizontal ? Gradient.Horizontal : Gradient.Vertical
            GradientStop { position: 0; color: Qt.alpha(hints.shade, edge.leading ? .92 : 0) }
            GradientStop { position: 1; color: Qt.alpha(hints.shade, edge.leading ? 0 : .92) }
        }
    }
    Edge {
        objectName: hints.viewport.objectName + "LeadingEdge"
        leading: true
        visible: hints.horizontal ? !hints.viewport.atXBeginning : !hints.viewport.atYBeginning
    }
    Edge {
        objectName: hints.viewport.objectName + "TrailingEdge"
        leading: false
        visible: hints.horizontal ? !hints.viewport.atXEnd : !hints.viewport.atYEnd
    }
}
