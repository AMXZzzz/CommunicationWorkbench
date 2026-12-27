pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import QtQuick.Controls
import QtQuick.Layouts

// Online update control panel embedded in "系统设置 → 关于与更新".
ColumnLayout {
    id: panel
    required property var theme
    property var updater: null
    signal notify(string message, string level)

    readonly property string state: updater ? updater.state : "idle"
    readonly property bool busy: state === "checking" || state === "downloading"
    readonly property color statusTone: state === "error" ? theme.red
                                      : state === "available" || state === "ready" ? theme.accentInk
                                      : state === "upToDate" ? theme.okInk
                                      : theme.muted

    function syncFields() {
        if (!updater || !feedInput) return
        feedInput.text = updater.feedUrl || ""
        autoCheckBox.checked = !!updater.autoCheck
    }
    function formatBytes(b) {
        if (b <= 0) return "0 B"
        if (b < 1024 * 1024) return (b / 1024).toFixed(0) + " KB"
        return (b / (1024 * 1024)).toFixed(1) + " MB"
    }

    Component.onCompleted: syncFields()
    onUpdaterChanged: syncFields()
    Connections {
        target: panel.updater
        function onConfigChanged() { panel.syncFields() }
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: boxCol.implicitHeight + 28
        radius: panel.theme.panelRadius
        color: panel.theme.recessed
        border.color: panel.state === "available" || panel.state === "ready" ? Qt.alpha(panel.theme.accentInk, 0.55) : panel.theme.line
        border.width: panel.theme.frameWidth

        ColumnLayout {
            id: boxCol
            anchors { left: parent.left; right: parent.right; top: parent.top; margins: 14 }
            spacing: 10

            // Top row: heading + version + live state pill
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                BenchText { theme: panel.theme; text: "在线更新"; font.pixelSize: 14; font.bold: true }
                Rectangle {
                    implicitWidth: verLab.implicitWidth + 12; implicitHeight: 20; radius: 4
                    color: panel.theme.surface; border.color: panel.theme.line
                    BenchText { id: verLab; anchors.centerIn: parent; theme: panel.theme; code: true; font.pixelSize: 11; text: panel.updater?.currentVersion ? "当前 v" + panel.updater.currentVersion : "版本信息不可用" }
                }
                Item { Layout.fillWidth: true }
                Rectangle {
                    visible: panel.updater && panel.updater.statusMessage.length > 0
                    implicitWidth: Math.min(280, stLab.implicitWidth + 16); implicitHeight: 22; radius: 11
                    color: Qt.alpha(panel.statusTone, 0.14); border.color: Qt.alpha(panel.statusTone, 0.50)
                    BenchText {
                        id: stLab; anchors.centerIn: parent; width: Math.min(implicitWidth, parent.width - 14)
                        theme: panel.theme; font.pixelSize: 11; font.weight: Font.DemiBold
                        color: panel.statusTone
                        text: panel.state === "error" ? "检查失败" : (panel.updater ? panel.updater.statusMessage : "")
                    }
                }
            }

            // Feed URL + auto check
            GridLayout {
                Layout.fillWidth: true; columns: 2; columnSpacing: 10; rowSpacing: 8
                BenchText { theme: panel.theme; secondary: true; Layout.preferredWidth: 88; text: "更新源地址" }
                VarInput {
                    id: feedInput
                    objectName: "updaterFeedUrl"
                    theme: panel.theme
                    Layout.fillWidth: true
                    enabled: !panel.busy
                    placeholderText: "github:AMXZzzz/CommunicationWorkbench 或 https://内网域名/latest.json"
                    Accessible.name: "更新源地址"
                }
                BenchText { theme: panel.theme; secondary: true; text: "自动检查" }
                WorkbenchCheckBox {
                    id: autoCheckBox
                    objectName: "updaterAutoCheck"
                    theme: panel.theme
                    enabled: !panel.busy
                    text: "启动软件 5 秒后静默检查一次新版本"
                }
            }

            // Action row
            RowLayout {
                Layout.fillWidth: true; spacing: 8
                ShellButton {
                    objectName: "updaterSaveBtn"
                    theme: panel.theme
                    enabled: !!panel.updater && !panel.busy
                    text: "保存更新源"
                    onClicked: {
                        panel.updater.saveSettings(feedInput.text, autoCheckBox.checked)
                        panel.notify("更新源设置已保存", "INF")
                    }
                }
                ShellButton {
                    objectName: "updaterCheckBtn"
                    theme: panel.theme
                    primary: panel.state === "idle" || panel.state === "upToDate" || panel.state === "error"
                    enabled: !!panel.updater && !panel.busy
                    text: panel.state === "checking" ? "检查中…" : "立即检查更新"
                    onClicked: {
                        panel.updater.saveSettings(feedInput.text, autoCheckBox.checked)
                        panel.updater.checkForUpdates(false)
                    }
                }
                ShellButton {
                    objectName: "updaterCancelBtn"
                    visible: panel.busy
                    theme: panel.theme
                    danger: true
                    text: "取消"
                    onClicked: panel.updater.cancel()
                }
                Item { Layout.fillWidth: true }
            }

            // Full wrapped error detail banner (never truncated)
            Rectangle {
                visible: panel.state === "error" && !!panel.updater && panel.updater.statusMessage.length > 0
                Layout.fillWidth: true
                implicitHeight: errDetail.implicitHeight + 16
                radius: 6
                color: Qt.alpha(panel.theme.red, 0.12)
                border.color: Qt.alpha(panel.theme.red, 0.45)
                BenchText {
                    id: errDetail
                    anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter; leftMargin: 10; rightMargin: 10 }
                    theme: panel.theme; font.pixelSize: 12; color: panel.theme.red
                    wrapMode: Text.Wrap
                    text: panel.updater ? panel.updater.statusMessage : ""
                }
            }

            // Available / Downloading / Ready release box
            Rectangle {
                visible: !!panel.updater && panel.updater.updateAvailable
                Layout.fillWidth: true
                implicitHeight: relCol.implicitHeight + 22
                radius: 7
                color: panel.theme.surface
                border.color: Qt.alpha(panel.theme.accentInk, 0.45)

                ColumnLayout {
                    id: relCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 11 }
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true; spacing: 8
                        BenchText { theme: panel.theme; font.bold: true; font.pixelSize: 13; color: panel.theme.accentInk; text: "新版本 v" + (panel.updater?.latestVersion || "") }
                        BenchText { visible: !!(panel.updater?.publishedAt); theme: panel.theme; secondary: true; code: true; font.pixelSize: 11; text: panel.updater?.publishedAt || "" }
                        Rectangle {
                            visible: !!(panel.updater?.expectedSha256)
                            implicitWidth: shaLab.implicitWidth + 10; implicitHeight: 18; radius: 4
                            color: panel.theme.greenSoft; border.color: Qt.alpha(panel.theme.okInk, 0.45)
                            BenchText { id: shaLab; anchors.centerIn: parent; theme: panel.theme; font.pixelSize: 10; color: panel.theme.okInk; text: "SHA-256 校验" }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    BenchText {
                        visible: !!(panel.updater?.releaseNotes)
                        Layout.fillWidth: true
                        theme: panel.theme
                        secondary: true
                        font.pixelSize: 12
                        wrapMode: Text.WordWrap
                        elide: Text.ElideNone
                        text: panel.updater?.releaseNotes || ""
                    }

                    // Download progress
                    ColumnLayout {
                        visible: panel.state === "downloading" || panel.state === "ready"
                        Layout.fillWidth: true; spacing: 4
                        ProgressBar {
                            Layout.fillWidth: true
                            from: 0; to: 1
                            value: panel.updater ? panel.updater.progress : 0
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            BenchText {
                                theme: panel.theme; code: true; secondary: true; font.pixelSize: 11
                                text: !panel.updater ? "" : panel.state === "ready"
                                    ? "下载完成 · " + panel.formatBytes(panel.updater.bytesTotal || panel.updater.bytesReceived)
                                    : panel.formatBytes(panel.updater.bytesReceived) + (panel.updater.bytesTotal > 0 ? " / " + panel.formatBytes(panel.updater.bytesTotal) + "  (" + Math.round(panel.updater.progress * 100) + "%)" : "")
                            }
                            Item { Layout.fillWidth: true }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true; spacing: 8
                        ShellButton {
                            objectName: "updaterDownloadBtn"
                            visible: panel.state === "available"
                            theme: panel.theme
                            primary: true
                            text: "下载安装包 v" + (panel.updater?.latestVersion || "")
                            onClicked: panel.updater.downloadUpdate()
                        }
                        ShellButton {
                            objectName: "updaterInstallBtn"
                            visible: panel.state === "ready"
                            theme: panel.theme
                            primary: true
                            text: "立即安装并重启"
                            onClicked: installConfirm.open()
                        }
                        Item { Layout.fillWidth: true }
                    }
                }
            }

            BenchText {
                Layout.fillWidth: true; theme: panel.theme; secondary: true; font.pixelSize: 11; wrapMode: Text.WordWrap; elide: Text.ElideNone
                text: "发布新版本只需运行 installer/build-installer.ps1，把生成的 Setup.exe 和 latest.json 放到内网静态目录或 GitHub Release，升级全程自动保留现场工程配置。"
            }
        }
    }

    WorkbenchPopup {
        id: installConfirm
        theme: panel.theme
        parent: Overlay.overlay
        anchors.centerIn: parent
        width: Math.min(440, parent ? parent.width - 32 : 440)
        height: confirmCol.implicitHeight + 36
        padding: 18
        modal: true; focus: true; closePolicy: Popup.CloseOnEscape
        background: Rectangle { radius: 8; color: panel.theme.surface; border.color: panel.theme.borderStrong }
        scrimColor: "#7004070A"
        onAboutToShow: cancelInst.forceActiveFocus()
        contentItem: ColumnLayout {
            id: confirmCol; spacing: 12
            BenchText { Layout.fillWidth: true; theme: panel.theme; font.pixelSize: 16; font.bold: true; text: "确认立即安装更新 v" + (panel.updater?.latestVersion || "") + "？" }
            BenchText { Layout.fillWidth: true; theme: panel.theme; wrapMode: Text.WordWrap; elide: Text.ElideNone
                text: "程序将自动退出并运行静默安装向导覆盖升级，完成后自动重新启动。\n请确认当前没有正在下发的设备脉冲或控制指令；你的现场工程配置与日志将原样保留。" }
            RowLayout {
                Layout.alignment: Qt.AlignRight; spacing: 8
                ShellButton { id: cancelInst; theme: panel.theme; text: "稍后再装"; onClicked: installConfirm.close() }
                ShellButton {
                    objectName: "updaterInstallAccept"
                    theme: panel.theme; primary: true; text: "退出并安装"
                    onClicked: {
                        installConfirm.close()
                        const err = panel.updater.installAndRestart()
                        if (err) panel.notify(err, "ERR")
                    }
                }
            }
        }
    }
}
