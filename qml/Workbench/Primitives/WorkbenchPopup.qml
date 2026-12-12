import QtQuick
import QtQuick.Controls

Popup {
    id: popup
    required property var theme
    property color scrimColor: "#7004070a"
    property PopupMotion motion: PopupMotion { surface: popup; animate: popup.theme.motionEnabled }
    Overlay.modal: WorkbenchScrim { color: popup.scrimColor; animate: popup.theme.motionEnabled }
}
