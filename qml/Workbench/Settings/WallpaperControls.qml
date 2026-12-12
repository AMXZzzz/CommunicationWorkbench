pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import QtQuick.Controls
import QtQuick.Layouts

Pane {
    id: control
    required property var theme
    padding: 8
    background: Rectangle {
        color: control.theme.workspacePanel
        radius: control.theme.panelRadius
        border.color: control.theme.line
    }
    contentItem: ColumnLayout {
        spacing: 6
        RowLayout {
            visible: !!control.theme.wallpaperCatalog
            Layout.fillWidth: true
            spacing: 12
            BenchText {
                theme: control.theme; secondary: true; Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: "程序目录中的图片会自动出现在这里，界面默认跟随图片明暗。"
            }
            WorkbenchCheckBox {
                objectName: "lockWallpaperDark"
                theme: control.theme; text: "锁定深色"
                checked: control.theme.wallpaperDarkLocked
                onToggled: control.theme.wallpaperDarkLocked = checked
            }
            ShellButton {
                theme: control.theme; text: "打开图片目录"
                onClicked: Qt.openUrlExternally(control.theme.wallpaperCatalog.directory)
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            BenchText { theme: control.theme; text: "背景透明度" }
            Slider {
                id: transparency
                objectName: "wallpaperTransparencySlider"
                Accessible.name: "背景透明度百分比"
                Layout.fillWidth: true
                Layout.maximumWidth: 320
                Layout.minimumWidth: 52
                implicitHeight: 30
                leftPadding: 7; rightPadding: 7
                from: 0; to: 100; stepSize: 1
                snapMode: Slider.SnapAlways
                value: control.theme.effectiveTransparency
                onMoved: control.theme.wallpaperTransparency = Math.round(value)
                background: Rectangle {
                    x: transparency.leftPadding; width: transparency.availableWidth
                    anchors.verticalCenter: parent.verticalCenter
                    height: 4; radius: 2; color: control.theme.borderStrong
                    Rectangle {
                        width: parent.width * transparency.position; height: parent.height
                        radius: parent.radius; color: control.theme.accent
                        anchors.left: transparency.mirrored ? undefined : parent.left
                        anchors.right: transparency.mirrored ? parent.right : undefined
                    }
                }
                handle: Rectangle {
                    x: transparency.leftPadding + transparency.visualPosition * (transparency.availableWidth - width)
                    anchors.verticalCenter: parent.verticalCenter
                    width: 14; height: 14; radius: 7; color: control.theme.accent
                    border.width: transparency.visualFocus ? 2 : 1
                    border.color: transparency.visualFocus ? control.theme.ink : control.theme.borderStrong
                }
            }
            WorkbenchSpinBox {
                theme: control.theme; objectName: "wallpaperTransparencyPercent"
                Accessible.name: "背景透明度百分比数值"
                from: 0; to: 100; editable: true
                value: control.theme.effectiveTransparency
                onValueModified: control.theme.wallpaperTransparency = value
            }
            BenchText { theme: control.theme; text: "%" }
            ShellButton {
                objectName: "resetWallpaperTransparency"; theme: control.theme; text: "恢复默认"
                enabled: control.theme.wallpaperTransparency >= 0
                onClicked: control.theme.wallpaperTransparency = -1
            }
            Item { Layout.fillWidth: true; Layout.preferredWidth: 0 }
        }
    }
}
