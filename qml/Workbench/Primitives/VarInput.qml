import QtQuick
import QtQuick.Controls

TextField {
    id: input
    required property var theme
    property bool clearable: false
    implicitHeight: 32
    leftPadding: 10
    rightPadding: clearButton.visible ? clearButton.width + 4 : 10
    function clearSearch() {
        clear()
        forceActiveFocus()
    }
    Keys.onEscapePressed: event => {
        event.accepted = clearButton.visible && !inputMethodComposing
        if (event.accepted) clearSearch()
    }
    AbstractButton {
        id: clearButton
        objectName: input.objectName + "Clear"
        visible: input.clearable && !input.readOnly && input.length > 0
        anchors.right: parent.right
        anchors.rightMargin: 3
        anchors.verticalCenter: parent.verticalCenter
        width: Math.min(26, input.height - 4)
        height: width
        hoverEnabled: true
        Accessible.name: "清空搜索"
        ToolTip.visible: hovered
        ToolTip.delay: 400
        ToolTip.text: "清空搜索 (Esc)"
        background: Rectangle {
            radius: 4
            color: clearButton.hovered ? input.theme.accentSoft : "transparent"
            border.color: clearButton.visualFocus ? input.theme.accent : "transparent"
        }
        contentItem: Text {
            text: "×"
            font.pixelSize: 18
            color: clearButton.hovered ? input.theme.ink : input.theme.muted
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        onClicked: input.clearSearch()
    }
    font.family: theme.font
    font.pixelSize: 12
    color: theme.ink
    placeholderTextColor: theme.muted
    selectionColor: theme.accent
    selectedTextColor: theme.accentText
    selectByMouse: true
    background: Rectangle {
        color: input.theme.recessed
        radius: input.theme.colors.corner ?? 6
        border.width: input.theme.frameWidth
        border.color: input.activeFocus ? input.theme.accent : input.theme.line
    }
}
