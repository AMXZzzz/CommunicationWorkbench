import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Mes
import QtQuick.Controls
import QtQuick.Shapes

Item {
    id: indicator
    required property var theme
    required property string label
    required property bool bound
    property bool invalid: false
    property string hint: ""
    implicitWidth: content.implicitWidth
    implicitHeight: Math.max(18, content.implicitHeight)
    Accessible.role: Accessible.StaticText
    Accessible.name: hint || label

    Row {
        id: content
        anchors.centerIn: parent
        spacing: 4
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 10; height: 10; radius: 5
            color: indicator.bound ? indicator.theme.okInk : "transparent"
            border.color: indicator.bound ? indicator.theme.okInk : indicator.invalid ? indicator.theme.amber : indicator.theme.muted
            Shape {
                anchors.fill: parent; visible: indicator.bound
                ShapePath {
                    fillColor: "transparent"; strokeColor: indicator.theme.surface; strokeWidth: 1.35
                    capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                    startX: 2.1; startY: 5.1
                    PathLine { x: 4.1; y: 7.0 }
                    PathLine { x: 7.9; y: 3.1 }
                }
            }
        }
        BenchText {
            theme: indicator.theme; text: indicator.label
            color: indicator.theme.muted; font.pixelSize: 11
        }
    }
    HoverHandler { id: hover; enabled: !!indicator.hint; blocking: false }
    ToolTip.visible: hover.hovered && !!hint
    ToolTip.delay: 450
    ToolTip.text: hint
}
