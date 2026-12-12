import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Flickable {
    id: scroll
    default property alias fields: form.data
    property alias spacing: form.spacing
    implicitHeight: form.implicitHeight
    contentWidth: width
    contentHeight: form.implicitHeight
    flickableDirection: Flickable.VerticalFlick
    boundsBehavior: Flickable.StopAtBounds
    clip: true
    onVisibleChanged: if (visible) contentY = 0
    ColumnLayout {
        id: form
        width: Math.max(0, scroll.width - (scroll.contentHeight > scroll.height ? 12 : 0))
        spacing: 8
    }
    ScrollBar.vertical: ScrollBar { policy: scroll.contentHeight > scroll.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff }
    FocusReveal { viewport: scroll }
}
