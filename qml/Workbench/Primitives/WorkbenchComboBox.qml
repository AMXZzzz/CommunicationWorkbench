pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Window

ComboBox {
    id: control
    required property var theme
    implicitWidth: 140
    implicitHeight: 32
    flat: true
    hoverEnabled: true
    font.family: theme.font
    font.pixelSize: 12
    leftPadding: mirrored ? 26 : 0
    rightPadding: mirrored ? 0 : 26
    palette.buttonText: enabled ? theme.ink : theme.muted
    palette.text: enabled ? theme.ink : theme.muted
    palette.highlight: theme.accent
    palette.highlightedText: theme.accentText

    background: Rectangle {
        color: control.theme.recessed
        radius: control.theme.buttonRadius
        border.width: control.theme.frameWidth
        border.color: control.activeFocus || control.popup.visible ? control.theme.accent
            : control.hovered ? control.theme.borderStrong : control.theme.line
    }
    indicator: Glyph {
        name: "chevronDown"; size: 14
        x: control.mirrored ? 7 : control.width - width - 7
        y: (control.height - height) / 2
        color: control.popup.visible ? control.theme.accentInk : control.theme.muted
        rotation: control.popup.visible ? 180 : 0
        Behavior on rotation { enabled: control.theme.motionEnabled; NumberAnimation { duration: 125; easing.type: Easing.OutCubic } }
    }
    delegate: ItemDelegate {
        id: option
        required property int index
        readonly property bool current: index === control.currentIndex
        highlighted: index === control.highlightedIndex
        width: ListView.view ? ListView.view.width : control.width
        height: 32
        padding: 8
        hoverEnabled: true
        text: control.textAt(index)
        ToolTip.visible: hovered && label.truncated && control.popup.opened
        ToolTip.text: text; ToolTip.delay: 500
        background: Rectangle {
            radius: control.theme.buttonRadius
            color: option.highlighted || option.hovered ? control.theme.accentSoft : control.theme.surface
            border.color: option.highlighted ? control.theme.borderStrong : "transparent"
        }
        contentItem: Text {
            id: label
            text: option.text; textFormat: Text.PlainText
            font.family: control.font.family; font.pixelSize: control.font.pixelSize
            font.weight: option.current ? Font.DemiBold : Font.Normal
            color: option.current || option.highlighted || option.hovered ? control.theme.accentInk : control.theme.ink
            verticalAlignment: Text.AlignVCenter; elide: Text.ElideRight
            rightPadding: 19
            Glyph { visible: option.current; name: "check"; size: 14; color: parent.color; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter }
        }
    }
    popup: Popup {
        y: control.height + 3
        width: Math.max(104, control.width)
        height: Math.min(contentItem.implicitHeight + 2 * padding, 320,
                         Math.max(0, control.Window.height - topMargin - bottomMargin))
        padding: 4; margins: 6
        transformOrigin: Item.Top
        background: Rectangle {
            color: control.theme.surface; radius: control.theme.panelRadius
            border.color: control.theme.borderStrong; border.width: control.theme.frameWidth
        }
        contentItem: ListView {
            implicitHeight: contentHeight; clip: true
            model: control.delegateModel; currentIndex: control.highlightedIndex
            highlightMoveDuration: 0; boundsBehavior: Flickable.StopAtBounds
            ScrollIndicator.vertical: ScrollIndicator {}
        }
    }
    property PopupMotion motion: PopupMotion { surface: control.popup; animate: control.theme.motionEnabled; compact: true }
}
