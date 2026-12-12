import QtQuick
import QtQuick.Controls

// Keeps hover tooltips readable even when the wrapped button is disabled.
// In Qt Quick a disabled Item ignores pointer hover, so the host catches it cleanly.
Item {
    id: host
    property string reason: ""
    property bool disabled: false
    HoverHandler { id: hover; blocking: false }
    ToolTip.visible: host.disabled && hover.hovered && host.reason !== ""
    ToolTip.delay: 260
    ToolTip.text: host.reason
}
