pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives

// Purely observe the configured channel. The terminal or an extension owns the connection.
ColumnLayout {
    id: reading
    required property var theme
    required property Item cardItem
    required property int cardIndex
    required property var channel
    required property bool online
    required property int revision
    spacing: 2

    // The working set mutates rows in place. A frozen catalog holds copies instead.
    readonly property double receivedAt: { void revision; return channel?.observedAt || 0 }
    readonly property bool received: receivedAt > 0
    readonly property bool historical: { void revision; return received && (!online || !!channel?.stale) }
    readonly property string message: { void revision; return received ? String(channel?.value ?? "") : "" }
    readonly property string format: {
        void revision
        const hex = received ? (channel?.rawHex ?? channel?.rxHex) : channel?.rxHex
        return !channel ? "" : hex ? "HEX" : "文本"
    }
    readonly property string bytes: {
        void revision
        return received && channel?.rawBytes >= 0 ? channel.rawBytes + " B" : "—"
    }
    readonly property string stamp: received ? Qt.formatTime(new Date(receivedAt), "HH:mm:ss.zzz") : "—"
    readonly property string preview: {
        if (!channel) return "未配置自由协议通道"
        if (!received) return "暂无接收数据"
        if (!message.length) return "空报文"
        // Keep line breaks visible without letting multi-line or very large frames resize the card.
        return message.slice(0, 128).replace(/\r\n|[\r\n\u2028\u2029]/g, "↵").replace(/\t/g, "⇥")
    }
    onVisibleChanged: if (!visible && detail?.visible) detail.close()
    onChannelChanged: if (detail?.visible && channel?.key !== detail.snapshot.key) detail.close()

    RowLayout {
        Layout.fillWidth: true
        spacing: 6
        BenchText {
            id: heading
            objectName: "fieldSoloChannel" + reading.cardIndex
            Layout.minimumWidth: 0; Layout.maximumWidth: implicitWidth
            theme: reading.theme; secondary: true
            text: reading.channel?.name || "自由协议"
            HoverHandler { id: nameHover; blocking: false }
            ToolTip.visible: nameHover.hovered && truncated
            ToolTip.delay: 350
            ToolTip.text: text
        }
        BenchText {
            theme: reading.theme; secondary: true
            visible: !!reading.channel
            text: reading.historical ? "· 上次接收" : "· 最近接收"
        }
        Item { Layout.fillWidth: true }
        BenchText {
            objectName: "fieldSoloTime" + reading.cardIndex
            theme: reading.theme; secondary: true; code: true
            text: reading.stamp
        }
    }
    AbstractButton {
        id: inspect
        objectName: "fieldSoloInspect" + reading.cardIndex
        Layout.fillHeight: true; Layout.fillWidth: true; Layout.minimumWidth: 0
        hoverEnabled: true
        enabled: reading.received
        Accessible.name: "查看完整报文 · " + heading.text
        ToolTip.visible: enabled && (hovered || visualFocus)
        ToolTip.delay: 450
        ToolTip.text: "查看完整报文"
        background: Rectangle {
            radius: reading.theme.buttonRadius
            color: inspect.hovered || inspect.visualFocus ? Qt.alpha(reading.theme.accentInk, .09) : "transparent"
        }
        contentItem: RowLayout {
            spacing: 4
            BenchText {
                objectName: "fieldSoloPreview" + reading.cardIndex
                Layout.fillWidth: true; Layout.minimumWidth: 0
                theme: reading.theme; code: reading.received
                text: reading.preview; maximumLineCount: 1
                font.pixelSize: reading.received ? 16 : 13
                font.bold: reading.received
                color: !reading.received || reading.historical ? reading.theme.muted : reading.theme.accentInk
            }
            Glyph {
                visible: reading.received
                name: "fullscreen"; size: 15
                color: inspect.hovered || inspect.visualFocus ? reading.theme.accentInk : reading.theme.muted
            }
        }
        onClicked: {
            // Pin the frame while the operator selects text, even if a new packet arrives.
            detail.snapshot = {key:reading.channel.key, name:heading.text, message:reading.message,
                               bytes:reading.bytes, format:reading.format, time:reading.stamp,
                               historical:reading.historical}
            detail.open()
        }
    }
    RowLayout {
        Layout.fillWidth: true
        BenchText {
            objectName: "fieldSoloFormat" + reading.cardIndex
            Layout.fillWidth: true; Layout.minimumWidth: 0
            theme: reading.theme; secondary: true
            text: (reading.historical ? "历史数据 · " : "") + reading.format
        }
        BenchText {
            objectName: "fieldSoloBytes" + reading.cardIndex
            theme: reading.theme; secondary: true; code: true
            text: reading.bytes
        }
    }

    Popup {
        id: detail
        objectName: "fieldSoloDetail" + reading.cardIndex
        property var snapshot: ({})
        parent: reading.cardItem
        implicitWidth: reading.cardItem.width; implicitHeight: reading.cardItem.height
        padding: 9; focus: true; margins: 4
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        onClosed: snapshot = ({})
        background: Rectangle {
            radius: reading.theme.panelRadius; color: reading.theme.surface
            border.color: reading.theme.borderStrong
        }
        contentItem: ColumnLayout {
            spacing: 4
            RowLayout {
                Layout.fillWidth: true
                BenchText {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    theme: reading.theme; font.bold: true
                    text: detail.snapshot.historical || reading.historical ? "历史报文" : "完整报文"
                }
                AbstractButton {
                    id: dismiss
                    objectName: "fieldSoloClose" + reading.cardIndex
                    implicitWidth: 24; implicitHeight: 24; hoverEnabled: true
                    Accessible.name: "关闭报文"
                    background: Rectangle {
                        radius: reading.theme.buttonRadius
                        color: dismiss.hovered || dismiss.visualFocus ? reading.theme.elevated : "transparent"
                    }
                    Glyph { anchors.centerIn: parent; name: "close"; size: 17; color: reading.theme.muted }
                    onClicked: detail.close()
                }
            }
            RowLayout {
                Layout.fillWidth: true
                BenchText {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    theme: reading.theme; code: true; secondary: true; text: detail.snapshot.time || ""
                }
                BenchText { theme: reading.theme; secondary: true; code: true; text: detail.snapshot.bytes || "" }
            }
            ScrollView {
                Layout.fillWidth: true; Layout.fillHeight: true
                Layout.minimumWidth: 0; Layout.minimumHeight: 0
                clip: true; contentWidth: availableWidth
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                TextArea {
                    objectName: "fieldSoloMessage" + reading.cardIndex
                    readOnly: true; selectByMouse: true; textFormat: TextEdit.PlainText
                    wrapMode: TextEdit.WrapAnywhere; rightPadding: 12
                    font.family: reading.theme.mono; font.pixelSize: 13
                    color: reading.theme.accentInk
                    placeholderText: "空报文"; placeholderTextColor: reading.theme.muted
                    text: detail.snapshot.message || ""
                    background: Rectangle { color: reading.theme.recessed; radius: reading.theme.buttonRadius }
                }
            }
            RowLayout {
                Layout.fillWidth: true
                BenchText {
                    Layout.fillWidth: true; Layout.minimumWidth: 0
                    theme: reading.theme; secondary: true; text: detail.snapshot.name || ""
                }
                BenchText { theme: reading.theme; secondary: true; text: detail.snapshot.format || "" }
            }
        }
    }
}
