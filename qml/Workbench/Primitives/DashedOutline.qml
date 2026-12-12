import QtQuick
import QtQuick.Shapes

Shape {
    id: outline
    required property color ink
    property real corner: 4
    ShapePath {
        fillColor: "transparent"
        strokeColor: outline.ink
        strokeWidth: 1
        strokeStyle: ShapePath.DashLine
        dashPattern: [3, 2]
        PathRectangle {
            x: 0.5
            y: 0.5
            width: Math.max(0, outline.width - 1)
            height: Math.max(0, outline.height - 1)
            radius: outline.corner
        }
    }
}
