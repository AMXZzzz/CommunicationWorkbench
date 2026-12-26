pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls

// The owner supplies the displayed sample, including frozen or unavailable values.
// This component never reads the variable or assumes a particular monitor model.
ToolTip {
    id: tip
    required property var theme
    required property var point
    property string heading: String(point?.name || address)
    property string readingText: ""
    property string unitText: String(point?.unit ?? "")
    property string diagnostic: ""
    property bool inspect: !!point
    property bool frozen: false
    property string summary: [heading, address, readingText, unitText].filter(Boolean).join("  ")
    readonly property string address: String(point?.address ?? "").trim()
    readonly property string note: String(point?.note ?? "").trim()
    readonly property string meta: [address, point?.kind, point?.access].filter(Boolean).join("  ·  ")
    readonly property string action: inspect && point
        ? (frozen ? "查看变量实时详情，监控页保持冻结" : "查看变量详情") : ""
    readonly property var hostWindow: parent?.Window.window
    text: [summary, note ? "备注　" + note : "", action].filter(Boolean).join("\n")
    delay: 380
    padding: 12
    margins: 8
    width: Math.min(note ? 320 : 296, Math.max(1, (hostWindow?.width || 336) - 16))
    height: Math.min(implicitHeight, 360, Math.max(1, (hostWindow?.height || 376) - 16))
    x: parent ? Math.round((parent.width - width) / 2) : 0
    y: -height - 8

    component TipText: Text {
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        elide: Text.ElideRight
        maximumLineCount: 4
        font.family: tip.theme.font
        font.pixelSize: 12
        color: tip.theme.ink
    }
    contentItem: Item {
        id: content
        readonly property string text: tip.text
        readonly property int lineCount: tip.point ? title.lineCount + value.lineCount +
            metadata.lineCount + status.lineCount + memo.lineCount + footer.lineCount : plain.lineCount
        readonly property bool elided: tip.point ? title.truncated || value.truncated || unit.truncated ||
            metadata.truncated || status.truncated || memo.truncated : plain.truncated
        readonly property bool truncated: elided || body.implicitHeight > viewport.height + 1
        readonly property real footerHeight: tip.action ? footer.implicitHeight : 0
        implicitHeight: body.implicitHeight + footerHeight
        // Reserve the action outside the bounded preview even in a small window.
        Item {
            id: viewport
            width: parent.width
            height: Math.max(0, parent.height - content.footerHeight)
            clip: true
            Column {
                id: body
                width: parent.width
                spacing: 7
                TipText {
                    id: plain
                    width: parent.width
                    visible: !tip.point
                    text: visible ? tip.text : ""
                    maximumLineCount: 10
                }
                Item {
                    id: header
                    visible: !!tip.point
                    width: parent.width
                    readonly property real unitSpace: unit.visible ? unit.width + 4 : 0
                    readonly property bool stacked: title.implicitWidth + value.implicitWidth + unitSpace + 12 > width
                    height: Math.max(title.height, value.y + Math.max(value.height, unit.height))
                    TipText {
                        id: title
                        objectName: "variableTipHeading"
                        text: tip.heading
                        font.pixelSize: 13
                        font.bold: true
                        width: header.stacked ? parent.width : Math.max(0, value.x - 8)
                    }
                    TipText {
                        id: value
                        objectName: "variableTipReading"
                        text: tip.readingText
                        font.family: tip.theme.mono
                        font.pixelSize: 14
                        font.bold: true
                        color: text === "—" ? tip.theme.muted : tip.theme.accentInk
                        wrapMode: Text.WrapAnywhere
                        width: Math.min(Math.ceil(implicitWidth), Math.max(0, parent.width - header.unitSpace))
                        x: header.stacked ? 0 : parent.width - width - header.unitSpace
                        y: header.stacked ? title.height + 4 : 0
                    }
                    TipText {
                        id: unit
                        visible: !!text
                        text: tip.unitText
                        width: Math.min(Math.ceil(implicitWidth), parent.width * .32)
                        x: value.x + value.width + 4
                        y: value.y + 2
                        font.pixelSize: 11
                        color: tip.theme.muted
                    }
                }
                TipText {
                    id: metadata
                    visible: !!text
                    width: parent.width
                    text: tip.meta
                    font.family: tip.theme.mono
                    font.pixelSize: 11
                    color: tip.theme.muted
                    maximumLineCount: 2
                }
                TipText {
                    id: status
                    objectName: "variableTipDiagnostic"
                    visible: !!text && !!tip.point
                    width: parent.width
                    text: tip.diagnostic
                    color: tip.theme.amber
                }
                Rectangle {
                    visible: !!tip.note
                    width: parent.width
                    height: memo.implicitHeight + 14
                    radius: 6
                    color: Qt.alpha(tip.theme.recessed, .9)
                    border.color: tip.theme.line
                    Rectangle {
                        x: 1; y: 5; width: 2; height: parent.height - 10; radius: 1
                        color: Qt.alpha(tip.theme.accentInk, .58)
                    }
                    TipText {
                        id: memo
                        objectName: "variableTipNote"
                        x: 10; y: 7; width: Math.max(0, parent.width - 20)
                        text: tip.note
                        maximumLineCount: 6
                        lineHeight: 1.25
                    }
                }
            }
        }
        TipText {
            id: footer
            objectName: "variableTipFooter"
            visible: !!tip.action
            width: parent.width
            anchors.bottom: parent.bottom
            topPadding: 13
            rightPadding: 16
            font.pixelSize: 11
            color: tip.theme.muted
            text: tip.frozen ? "点击查看实时详情 · 监控保持冻结"
                             : content.elided ? "内容较长，点击查看完整详情" : "点击此行查看变量详情"
            Rectangle { y: 6; width: parent.width; height: 1; color: tip.theme.line }
            Glyph { anchors.right: parent.right; y: 13; name: "right"; size: 12; color: tip.theme.accentInk }
        }
    }
    background: Rectangle {
        color: Qt.alpha(tip.theme.elevated, .99)
        radius: 8
        border.color: tip.theme.borderStrong
        Rectangle {
            z: -1; x: -2; y: 3; width: parent.width + 4; height: parent.height + 4
            radius: parent.radius + 2
            color: Qt.rgba(0, 0, 0, tip.theme.dark ? .36 : .14)
        }
    }
}
