import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Flickable {
    id: strip
    default property alias actions: actions.data
    property alias spacing: actions.spacing
    readonly property bool overflow: contentWidth > width
    implicitHeight: actions.implicitHeight + (overflow ? 8 : 0)
    contentWidth: Math.max(width, actions.implicitWidth)
    contentHeight: height
    flickableDirection: Flickable.HorizontalFlick
    boundsBehavior: Flickable.StopAtBounds
    clip: true
    RowLayout {
        id: actions
        width: strip.contentWidth
        height: Math.max(0, strip.height - (strip.overflow ? 8 : 0))
        spacing: 8
    }
    ScrollBar.horizontal: ScrollBar { policy: strip.overflow ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff }
    WheelHandler {
        enabled: strip.overflow
        target: null
        onWheel: event => {
            const delta = event.pixelDelta.x || event.pixelDelta.y || (event.angleDelta.x || event.angleDelta.y) / 3
            strip.contentX = Math.max(0, Math.min(strip.contentWidth - strip.width, strip.contentX - delta))
            event.accepted = true
        }
    }
    FocusReveal { viewport: strip; horizontal: true }
}
