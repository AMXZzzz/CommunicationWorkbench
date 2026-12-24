import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives

Rectangle {
    id: bar
    required property var theme
    required property var outcome
    objectName: "fieldOutcomeBar"
    readonly property bool hasOutcome: !!outcome.title
    readonly property int serial: outcome.serial || 0
    readonly property bool pending: hasOutcome && outcome.complete < outcome.total
    readonly property bool failed: hasOutcome && outcome.complete > outcome.success
    readonly property color ink: !hasOutcome ? theme.muted : failed ? theme.red : pending ? theme.accentInk : theme.okInk
    readonly property string caption: hasOutcome ? (outcome.caption || outcome.title) : "暂无记录"
    readonly property string status: {
        if (!hasOutcome) return "操作回执"
        if (outcome.cancelled) return "已取消"
        if (outcome.replaced) return failed ? "扩展执行失败" : "扩展已执行"
        if (pending) return "下发中  " + outcome.complete + "/" + outcome.total + " 已应答"
        const count = outcome.success + "/" + outcome.total
        if (failed) return outcome.success ? "部分失败  " + count + " 已确认" : "下发失败"
        return "写入已确认  " + count
    }
    readonly property bool expanded: details.visible
    onSerialChanged: details.close()
    onVisibleChanged: if (!visible) details.close()
    // Keep the controls below the receipt stationary, including on the first write.
    implicitHeight: 34
    radius: theme.panelRadius
    color: Qt.tint(Qt.alpha(theme.surface, 1), Qt.alpha(ink, theme.dark ? 0.09 : 0.06))
    border.color: Qt.tint(theme.line, Qt.alpha(ink, 0.36))

    RowLayout {
        anchors { fill: parent; leftMargin: 11; rightMargin: 6 }
        spacing: 8
        Glyph { size: 16; name: !bar.hasOutcome ? "log" : bar.failed ? "alert" : bar.pending ? "clock" : "check"; color: bar.ink }
        BenchText {
            theme: bar.theme; text: bar.status; color: bar.ink
            font.bold: true; font.pixelSize: 12
        }
        Rectangle { implicitWidth: 1; implicitHeight: 14; color: bar.border.color }
        BenchText {
            id: summary
            objectName: "fieldOutcomeSummary"
            Layout.fillWidth: true; Layout.minimumWidth: 0
            theme: bar.theme; secondary: !bar.hasOutcome
            maximumLineCount: 1
            text: !bar.expanded && bar.outcome.firstError
                ? bar.outcome.firstError.replace(/[\r\n]+/g, " ") + "    " + bar.caption : bar.caption
            ToolTip.visible: truncated && hover.hovered
            ToolTip.text: text
            HoverHandler { id: hover }
        }
        ShellButton {
            id: toggle
            objectName: "fieldOutcomeToggle"
            theme: bar.theme; implicitHeight: 24
            visible: !!bar.outcome.details?.length
            text: bar.expanded ? "收起" : "明细"
            glyph: bar.expanded ? "down" : "right"
            Accessible.name: bar.expanded ? "收起下发明细" : "查看下发明细"
            onClicked: bar.expanded ? details.close() : details.open()
        }
    }
    Popup {
        id: details
        objectName: "fieldOutcomePopup"
        parent: toggle
        x: toggle.width - width; y: toggle.height + 9
        width: Math.min(bar.width, 400)
        height: Math.min(108, body.implicitHeight) + 2 * padding
        padding: 10; margins: 6; focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        onAboutToShow: contentItem.contentY = 0
        background: Rectangle {
            radius: bar.radius; color: bar.color; border.color: bar.border.color
        }
        contentItem: Flickable {
            contentWidth: width; contentHeight: body.implicitHeight
            clip: true; boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            BenchText {
                id: body
                objectName: "fieldOutcomeDetails"
                theme: bar.theme; width: Math.max(0, parent.width - 12)
                wrapMode: Text.Wrap; elide: Text.ElideNone
                text: bar.expanded ? (summary.truncated ? bar.caption + "\n" : "") + (bar.outcome.details || []).join("\n") : ""
            }
        }
    }
}
