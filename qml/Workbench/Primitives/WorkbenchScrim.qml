import QtQuick

Rectangle {
    required property bool animate
    color: "#7004070a"
    Behavior on opacity { enabled: animate; NumberAnimation { duration: 125; easing.type: Easing.OutQuad } }
}
