import QtQuick
import QtQuick.Window

QtObject {
    id: behavior
    required property Flickable viewport
    property bool horizontal: false
    readonly property Connections focusChanges: Connections {
        target: behavior.viewport.Window.window
        enabled: behavior.viewport.visible
        function onActiveFocusItemChanged() { behavior.revealFocusedItem() }
    }
    readonly property real available: horizontal ? viewport.width : viewport.height
    readonly property real extent: horizontal ? viewport.contentWidth : viewport.contentHeight
    onAvailableChanged: Qt.callLater(revealFocusedItem)
    onExtentChanged: Qt.callLater(revealFocusedItem)

    function revealFocusedItem() {
        if (!viewport.visible || !focusChanges.target || extent <= available) return
        const field = focusChanges.target.activeFocusItem
        let ancestor = field
        while (ancestor && ancestor !== viewport.contentItem) ancestor = ancestor.parent
        if (!ancestor) return
        const point = field.mapToItem(viewport.contentItem, 0, 0)
        const start = horizontal ? point.x : point.y
        const length = horizontal ? field.width : field.height
        const offset = horizontal ? viewport.contentX : viewport.contentY
        if (length > available) return
        const next = start < offset ? start : Math.max(offset, start + length - available)
        const bounded = Math.max(0, Math.min(next, extent - available))
        if (horizontal) viewport.contentX = bounded
        else viewport.contentY = bounded
    }
}
