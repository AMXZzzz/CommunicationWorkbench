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
    readonly property bool pending: hasOutcome && (outcome.checking || outcome.complete < outcome.total)
    readonly property bool failed: hasOutcome && (!!outcome.postError || outcome.complete > outcome.success)
    readonly property color ink: outcome.cancelled ? theme.amber : failed ? theme.red : pending ? theme.accentInk : theme.okInk
    readonly property string caption: outcome.caption || outcome.title || ""
    readonly property string status: {
        if (!hasOutcome) return ""
        if (outcome.cancelled) return "已取消"
        if (outcome.checking) return "扩展核对中"
        if (outcome.postError) return "后续操作失败"
        if (outcome.replaced) return failed ? "扩展执行失败" : "扩展已执行"
        if (pending) return "下发中  " + outcome.complete + "/" + outcome.total + " 已应答"
        const count = outcome.success + "/" + outcome.total
        if (failed) return outcome.success ? "部分失败  " + count + " 已确认" : "下发失败"
        return "写入已确认  " + count
    }
    readonly property bool expanded: details.visible
    readonly property real detailHeight: expanded ? details.height + 8 : 0
    property bool minimized: false
    property bool dismissed: false
    visible: hasOutcome && !dismissed
    implicitWidth: minimized ? implicitHeight : 640
    implicitHeight: 38
    radius: minimized ? height / 2 : 10
    color: Qt.tint(Qt.alpha(theme.surface, 1), Qt.alpha(ink, theme.dark ? 0.13 : 0.08))
    border.color: Qt.tint(theme.line, Qt.alpha(ink, 0.52))

    // Replies to the same dispatch update in place. A new dispatch always starts open.
    onSerialChanged: {
        details.close()
        dismissed = false
        minimized = false
        if (collapse.running) collapse.restart()
    }
    onVisibleChanged: {
        if (!visible) details.close()
        else if (theme.motionEnabled) slide.restart()
    }
    transform: Translate {
        NumberAnimation on y {
            id: slide
            running: false; from: 12; to: 0
            duration: bar.theme.transitionDuration; easing.type: Easing.OutCubic
        }
    }
    Timer {
        id: collapse
        objectName: "fieldOutcomeCollapse"
        interval: 6000
        running: bar.visible && !bar.minimized && !bar.pending && !bar.failed && !bar.outcome.cancelled
                 && !bar.expanded && !overBar.hovered && !toggle.visualFocus && !dismiss.visualFocus
        onTriggered: bar.minimized = true
    }
    Rectangle {
        z: -1; x: -2; y: 2; width: bar.width + 4; height: bar.height + 3
        radius: bar.radius + 2; color: Qt.rgba(0, 0, 0, bar.theme.dark ? 0.22 : 0.09)
    }
    // Don't let a press on the bubble reach a station command underneath.
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }
    HoverHandler { id: overBar }
    AbstractButton {
        objectName: "fieldOutcomeRestore"
        visible: bar.minimized
        anchors.fill: parent
        hoverEnabled: true
        Accessible.name: "展开操作回执，" + bar.status + "，" + bar.caption
        ToolTip.visible: hovered || visualFocus
        ToolTip.text: bar.status + " · " + bar.caption + "\n点击展开回执"
        background: Rectangle {
            radius: bar.radius
            color: parent.hovered || parent.visualFocus ? Qt.alpha(bar.ink, 0.16) : "transparent"
        }
        Glyph { anchors.centerIn: parent; name: "check"; size: 22; color: bar.ink }
        onClicked: {
            const keyboard = visualFocus
            bar.minimized = false
            if (keyboard) (toggle.visible ? toggle : dismiss).forceActiveFocus(Qt.TabFocusReason)
        }
    }

    RowLayout {
        visible: !bar.minimized
        anchors { fill: parent; leftMargin: 11; rightMargin: 6 }
        spacing: 8
        Glyph { size: 16; name: bar.outcome.cancelled ? "close" : bar.failed ? "alert" : bar.pending ? "clock" : "check"; color: bar.ink }
        BenchText {
            theme: bar.theme; text: bar.status; color: bar.ink
            font.bold: true; font.pixelSize: 12
        }
        Rectangle { implicitWidth: 1; implicitHeight: 14; color: bar.border.color }
        BenchText {
            id: summary
            objectName: "fieldOutcomeSummary"
            Layout.fillWidth: true; Layout.minimumWidth: 0
            theme: bar.theme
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
        AbstractButton {
            id: dismiss
            objectName: "fieldOutcomeDismiss"
            visible: !bar.pending
            implicitWidth: 26; implicitHeight: 26; hoverEnabled: true
            Accessible.name: "关闭操作回执"
            ToolTip.visible: hovered
            ToolTip.text: Accessible.name
            background: Rectangle {
                radius: bar.theme.buttonRadius
                color: dismiss.hovered || dismiss.visualFocus ? Qt.alpha(bar.ink, 0.16) : "transparent"
            }
            Glyph { anchors.centerIn: parent; name: "close"; size: 17; color: bar.theme.muted }
            onClicked: bar.dismissed = true
        }
    }
    Popup {
        id: details
        objectName: "fieldOutcomePopup"
        parent: bar
        x: bar.width - width; y: -height - 8
        width: Math.min(bar.width, 400)
        // Keep the toolbar and unrelated notifications reachable in short windows.
        height: Math.min(144, body.implicitHeight, Math.max(48, bar.y - 96)) + 2 * padding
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
