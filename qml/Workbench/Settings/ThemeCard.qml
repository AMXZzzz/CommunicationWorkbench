import QtQuick
import Workbench.Primitives
import QtQuick.Controls
import QtQuick.Layouts

AbstractButton {
    id: card
    required property var choice
    required property var theme
    readonly property bool current: theme.themeId === choice.id
    objectName: "themeCard_" + choice.id
    text: choice.name
    Accessible.name: text
    Accessible.description: choice.description
    Accessible.checkable: true
    Accessible.checked: current
    hoverEnabled: true
    implicitHeight: choice.wallpaper ? 167 : 110
    padding: 8
    background: Rectangle {
        color: card.theme.surface
        InteractionTint { theme: card.theme; hovered: card.hovered; pressed: card.down }
        border.color: card.current || card.visualFocus ? card.theme.accentInk : card.theme.borderStrong
        border.width: card.current || card.visualFocus ? 2 : 1
        radius: 6
    }
    contentItem: ColumnLayout {
        spacing: 4
        Rectangle {
            Layout.fillWidth: true; Layout.preferredHeight: card.choice.wallpaper ? 108 : 51
            color: card.choice.base; border.color: card.choice.line; radius: 3; clip: true
            Loader {
                anchors.fill: parent
                active: card.choice.draftingGrid === true
                sourceComponent: DraftingGrid { pitch: 6 }
            }
            Image {
                visible: !!card.choice.wallpaper
                anchors.fill: parent
                source: card.theme.wallpaperUrl(card.choice)
                autoTransform: true
                cache: !card.choice.localWallpaper
                retainWhileLoading: !!card.choice.localWallpaper
                sourceSize.width: 640
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                WallpaperShade { anchors.fill: parent; theme: card.theme; visible: card.current }
            }
            Rectangle { anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: 1 }
                visible: !card.choice.wallpaper
                width: Math.round(parent.width * 0.18); color: card.choice.sidebar
                Rectangle { x: 3; y: 9; width: parent.width - 6; height: 5; radius: 2; color: card.choice.navAccent || card.choice.accentInk }
            }
            RowLayout {
                visible: !card.choice.wallpaper
                anchors { fill: parent; margins: 5; leftMargin: Math.round(parent.width*0.18)+5 }
                spacing: 4
                Repeater {
                    model: [card.choice.okInk, card.choice.amber, card.choice.red]
                    delegate: Rectangle {
                        required property color modelData
                        Layout.fillWidth:true; Layout.fillHeight:true; Layout.preferredWidth:1
                        radius:card.choice.corner ?? 2; border.width:card.choice.stroke || 1
                        color:card.choice.surface; border.color:card.choice.line
                        Rectangle {x:4;y:7;width:6;height:6;radius:3;color:parent.modelData}
                        Rectangle {x:4;y:20;width:Math.max(4,parent.width*0.58);height:3;color:card.choice.muted}
                    }
                }
            }
        }
        RowLayout {
            Layout.fillWidth:true
            BenchText {Layout.fillWidth:true;theme:card.theme;text:card.text;font.bold:true}
            Glyph {visible:card.current;name:"check";size:15;color:card.theme.accentInk}
        }
        BenchText {Layout.fillWidth:true;theme:card.theme;secondary:true;text:card.choice.description;font.pixelSize:11}
    }
}
