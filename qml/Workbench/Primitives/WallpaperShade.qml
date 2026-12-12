import QtQuick

Rectangle {
    id: shade
    required property var theme
    gradient: Gradient {
        orientation: Gradient.Horizontal
        GradientStop { position: 0; color: Qt.alpha(shade.theme.base, shade.theme.shadeLeft) }
        GradientStop { position: 1; color: Qt.alpha(shade.theme.base, shade.theme.shadeRight) }
    }
}
