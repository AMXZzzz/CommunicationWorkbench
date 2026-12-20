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
import QtQuick.Layouts

Rectangle {
    id: bar
    objectName: "workbenchTitleBar"
    required property var theme
    required property string pageName
    required property real captionButtonsWidth
    property bool fullScreen: false
    signal toggleFullScreen()
    signal openManual()
    property int onlineCount: 0
    property var extensionBridge:null
    property int taskCount:0
    property int taskErrors:0
    signal openTasks()
    signal chooseTheme(string key)
    implicitHeight: 44
    color: theme.titlebar

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 14
        anchors.rightMargin: bar.captionButtonsWidth + 10
        spacing: 10

        Image {
            readonly property int rasterSize: Math.round(16 * bar.Screen.devicePixelRatio)
            Layout.preferredWidth: 16
            Layout.preferredHeight: 16
            source: Qt.resolvedUrl("../../../remote/workbench.svg")
            sourceSize: Qt.size(rasterSize, rasterSize)
        }
        Text {
            text: "通讯调试工具"
            visible:bar.width>=705 || !bar.taskCount&&!bar.taskErrors
            color: bar.theme.ink
            font { family: bar.theme.headingFont; pixelSize: 15; weight: Font.DemiBold }
        }
        Glyph { name: "chevron"; size: 13; color: bar.theme.dim }
        Text {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: bar.pageName
            color: bar.theme.muted
            font { family: bar.theme.font; pixelSize: 13 }
            elide: Text.ElideRight
        }
        RowLayout {
            visible: bar.width - bar.captionButtonsWidth - (bar.extensionBridge?.actions.length?100:0) >= (bar.taskCount+bar.taskErrors>0?690:540)
            spacing: 6
            Rectangle { implicitWidth: 6; implicitHeight: 6; radius: 3; color: bar.onlineCount ? bar.theme.green : bar.theme.dim }
            Text {
                text: "现场通讯 · "+bar.onlineCount+" 在线"
                color: bar.theme.muted
                font { family: bar.theme.font; pixelSize: 12 }
            }
        }
        Rectangle {
            visible: bar.width - bar.captionButtonsWidth - (bar.extensionBridge?.actions.length?100:0) >= (bar.taskCount+bar.taskErrors>0?690:540)
            Layout.leftMargin: 3
            implicitWidth: 1
            implicitHeight: 15
            color: bar.theme.line
        }
        RowLayout {
            objectName: "titleActionArea"
            spacing: 4
            ExtensionActions {
                theme:bar.theme;bridge:bar.extensionBridge;compact:bar.width<920
            }
            ShellButton {
                objectName:"taskCenterButton"
                theme:bar.theme
                visible:bar.taskCount+bar.taskErrors>0
                danger:bar.taskErrors>0
                glyph:danger?"alert":"start"
                text:(bar.width<790?"任务 ":"后台任务 ")+bar.taskCount+(danger?" · "+bar.taskErrors+" 异常":"")
                onClicked:bar.openTasks()
            }
            AbstractButton {
                id: appearanceButton
                objectName: "titleBarActions"
                implicitHeight: 30
                implicitWidth: 69
                text: "外观"
                Accessible.name: text
                hoverEnabled: true
                onClicked: appearanceMenu.open()
                background: Rectangle {
                    radius: 4
                    color: appearanceButton.hovered || appearanceMenu.visible ? bar.theme.elevated : "transparent"
                    border.color: appearanceButton.visualFocus ? bar.theme.accentInk : "transparent"
                }
                contentItem: Row {
                    spacing: 5
                    leftPadding: 5
                    Glyph { anchors.verticalCenter: parent.verticalCenter; size: 15; name: bar.theme.dark ? "moon" : "sun"; color: bar.theme.muted }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: appearanceButton.text
                        color: bar.theme.ink
                        font { family: bar.theme.font; pixelSize: 12 }
                    }
                    Glyph { anchors.verticalCenter: parent.verticalCenter; size: 11; name: "down"; color: bar.theme.dim }
                }
                Menu {
                    id: appearanceMenu
                    objectName: "appearanceMenu"
                    popupType: Popup.Item
                    transformOrigin: Item.TopRight
                    property PopupMotion motion: PopupMotion { surface: appearanceMenu; animate: bar.theme.motionEnabled; compact: true }
                    title: "界面外观"
                    height: bar.Window.window ? Math.min(implicitHeight, bar.Window.window.height - bar.height - 12) : implicitHeight
                    x: appearanceButton.width - width
                    y: appearanceButton.height + 5
                    width: 216
                    padding: 5
                    background: Rectangle {
                        color: bar.theme.surface
                        border.color: bar.theme.borderStrong
                        radius: 6
                    }
                    Instantiator {
                        model: bar.theme.groups.reduce((items, group) =>
                            items.concat({heading: true, name: group.name}, group.choices), [])
                        delegate: ThemeChoice {
                            required property var modelData
                            choice: modelData
                        }
                        onObjectAdded: (index, item) => appearanceMenu.insertItem(index, item)
                        onObjectRemoved: (index, item) => appearanceMenu.removeItem(item)
                    }
                }
            }
            ShellButton {
                id: screenButton
                objectName: "toggleFullScreen"
                theme: bar.theme
                glyph: bar.fullScreen ? "exit-fullscreen" : "fullscreen"
                text: bar.fullScreen ? "退出全屏" : "全屏"
                Accessible.description: "F11"
                ToolTip.visible: hovered
                ToolTip.delay: 550
                ToolTip.text: text + " (F11)"
                onClicked: bar.toggleFullScreen()
            }
            ShellButton {
                objectName: "titleManualButton"
                theme: bar.theme
                glyph: "book"
                text: "手册"
                Accessible.description: "F1"
                ToolTip.visible: hovered
                ToolTip.delay: 450
                ToolTip.text: "使用手册 (F1)"
                onClicked: bar.openManual()
            }
        }
    }
    Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 1
        color: bar.theme.line
        Rectangle {
            visible: bar.theme.colors.doubleRule === true
            anchors { left: parent.left; right: parent.right; bottom: parent.top; bottomMargin: 2 }
            height: 1; color: bar.theme.accent
        }
    }
    WindowCaptionButtons {
        anchors { right: parent.right; top: parent.top }
        window: bar.Window.window
        theme: bar.theme
    }

    component ThemeChoice: MenuItem {
        id: option
        required property var choice
        readonly property bool heading: choice.heading === true
        objectName: heading ? "" : "themeMenu_" + choice.id
        text: choice.name
        implicitHeight: heading ? 27 : 42
        enabled: !heading
        checkable: !heading
        autoExclusive: true
        checked: choice.id === bar.theme.themeId
        Accessible.name: text
        Accessible.description: choice.description || ""
        onTriggered: bar.chooseTheme(choice.id)
        indicator: null
        padding: 8
        background: Rectangle {
            radius: 4
            color: option.highlighted || option.hovered ? bar.theme.elevated : "transparent"
        }
        contentItem: RowLayout {
            spacing: 9
            Rectangle {
                visible: !option.heading
                implicitWidth: 22; implicitHeight: 22; radius: 4
                color: option.choice.surface || "transparent"; border.color: option.choice.borderStrong || "transparent"
                Rectangle { anchors.centerIn: parent; width: 10; height: 10; radius: 5; color: option.choice.accent || "transparent" }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Text { Layout.fillWidth: true; elide: Text.ElideMiddle; textFormat: Text.PlainText; text: option.text; color: option.heading ? bar.theme.muted : bar.theme.ink; font { family: bar.theme.font; pixelSize: option.heading ? 11 : 13; bold: option.heading } }
                Text { visible: !option.heading; text: option.choice.description || ""; color: bar.theme.muted; font { family: bar.theme.font; pixelSize: 11 } }
            }
            Glyph { size: 14; name: "check"; opacity: option.checked ? 1 : 0; color: bar.theme.accentInk }
        }
    }
}
