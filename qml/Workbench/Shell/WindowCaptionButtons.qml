pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Theme
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import Workbench.Mes
import Workbench.Lines
import Workbench.Devices
import Workbench.Templates
import Workbench.Variables
import Workbench.Log
import Workbench.Settings
import QtQuick.Controls

Item {
    id: buttons
    objectName: "nativeCaptionButtons"
    required property var window
    required property var theme
    property int hoveredButton: -1
    property int pressedButton: -1
    property real captionHeight: 32
    readonly property Item popupLayer: Overlay.overlay
    width: window && window.visibility !== Window.FullScreen ? window.captionButtonsWidth : 0
    height: captionHeight
    visible: width > 0

    // Windows handles all pointer input and system commands in these three regions.
    // Qt Quick paints their glyphs because the swap chain covers the DWM frame.
    Row {
        anchors.fill: parent
        Repeater {
            model: 3
            Rectangle {
                required property int index
                width: buttons.width / 3
                height: buttons.height
                color: {
                    if (buttons.hoveredButton !== index && buttons.pressedButton !== index)
                        return "transparent"
                    if (index === 2)
                        return buttons.pressedButton === index ? "#a5271a" : "#c42b1c"
                    return buttons.theme.elevated
                }
                Text {
                    anchors.centerIn: parent
                    text: parent.index === 0 ? "\uE921" : parent.index === 2 ? "\uE8BB"
                          : buttons.window && buttons.window.visibility === Window.Maximized ? "\uE923" : "\uE922"
                    color: parent.index === 2 && (buttons.hoveredButton === 2 || buttons.pressedButton === 2)
                           ? "#ffffff" : buttons.theme.ink
                    font.family: "Segoe MDL2 Assets"
                    font.pixelSize: 10
                    renderType: Text.NativeRendering
                    Accessible.ignored: true
                }
            }
        }
    }
}
