import QtQuick
import QtQuick.Controls

Dialog {
    id: dialog
    required property var theme
    property PopupMotion motion: PopupMotion { surface: dialog; animate: dialog.theme.motionEnabled }
    Overlay.modal: WorkbenchScrim { animate: dialog.theme.motionEnabled }
}
