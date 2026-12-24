pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives

AbstractButton {
    id: control
    property string glyph: ""
    property string hint: ""
    property color tint: "#bdc4cf"
    property bool primary: false
    property bool selected: false
    property int iconSize: 16
    implicitHeight: 29
    implicitWidth: Math.max(28, contentItem.implicitWidth + 16)
    hoverEnabled: true
    focusPolicy: Qt.TabFocus
    Accessible.name: text || hint
    ToolTip.visible: hovered && hint.length > 0
    ToolTip.text: hint
    ToolTip.delay: 500
    background: Rectangle {
        radius: 4
        border.color:control.visualFocus?"#93c9ff":"transparent"
        color: control.primary ? (control.hovered ? "#1686d6" : "#086abe")
            : control.selected ? "#23456a" : control.hovered ? "#343841" : "transparent"
        Behavior on color { ColorAnimation { duration: 90 } }
    }
    contentItem: RowLayout {
        spacing: 6
        Item { Layout.fillWidth: true }
        Glyph { visible: !!control.glyph; name: control.glyph; size: control.iconSize; color: control.primary ? "white" : control.tint }
        Ink { visible: !!control.text; text: control.text; color: control.primary ? "white" : control.tint; font.pixelSize: 12 }
        Item { Layout.fillWidth: true }
    }
}
