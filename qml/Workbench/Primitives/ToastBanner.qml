import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Anti-flood severity toast banner.
// Identical notices arriving within 1.5 s coalesce into a repeat counter instead of spamming.
Rectangle {
    id: toast
    required property var theme
    property string message: ""
    property string level: "INF"
    property string source: ""
    property int repeatCount: 1
    property double lastShownAt: 0
    property bool open: false
    signal openLogs()

    readonly property color tone: level === "ERR" ? theme.red
                                : level === "WRN" ? theme.amber
                                : theme.accentInk
    readonly property string iconName: level === "ERR" ? "alert"
                                     : level === "WRN" ? "info"
                                     : "check"

    function show(text, severity, origin) {
        const now = Date.now()
        const nextLevel = severity || "INF"
        const nextSource = origin || ""
        if (open && text === message && nextLevel === level && now - lastShownAt < 1500) {
            repeatCount += 1
        } else {
            message = text
            level = nextLevel
            source = nextSource
            repeatCount = 1
        }
        lastShownAt = now
        open = true
        autoHide.interval = nextLevel === "ERR" ? 6500 : nextLevel === "WRN" ? 4800 : 3200
        autoHide.restart()
    }
    function dismiss() {
        autoHide.stop()
        open = false
    }

    implicitWidth: Math.min(460, Math.max(220, content.implicitWidth + 32))
    implicitHeight: Math.max(40, content.implicitHeight + 16)
    radius: Math.min(10, theme.panelRadius + 2)
    color: theme.surface
    border.color: Qt.alpha(tone, 0.56)
    border.width: theme.frameWidth
    opacity: open ? 1 : 0
    visible: opacity > 0.01
    transform: Translate {
        y: toast.open ? 0 : 12
        Behavior on y {
            enabled: toast.theme.motionEnabled
            NumberAnimation { duration: toast.theme.transitionDuration; easing.type: Easing.OutCubic }
        }
    }
    Behavior on opacity {
        enabled: toast.theme.motionEnabled
        NumberAnimation { duration: toast.open ? toast.theme.transitionDuration : 120; easing.type: Easing.OutCubic }
    }

    Timer {
        id: autoHide
        repeat: false
        onTriggered: if (!hover.hovered) toast.open = false
    }
    HoverHandler {
        id: hover
        onHoveredChanged: if (!hovered && toast.open) autoHide.restart()
    }

    // Left severity bar
    Rectangle {
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: toast.border.width }
        width: 4
        topLeftRadius: toast.radius - toast.border.width
        bottomLeftRadius: topLeftRadius
        color: toast.tone
    }

    RowLayout {
        id: content
        anchors { fill: parent; leftMargin: 14; rightMargin: 10; topMargin: 8; bottomMargin: 8 }
        spacing: 8
        Glyph { name: toast.iconName; size: 15; color: toast.tone }
        BenchText {
            Layout.fillWidth: true
            Layout.maximumWidth: 330
            theme: toast.theme
            text: (toast.source ? toast.source + " · " : "") + toast.message
            wrapMode: Text.WordWrap
            maximumLineCount: 2
            font.pixelSize: 12
        }
        Rectangle {
            visible: toast.repeatCount > 1
            implicitWidth: repLabel.implicitWidth + 10
            implicitHeight: 18
            radius: 9
            color: Qt.alpha(toast.tone, 0.16)
            border.color: Qt.alpha(toast.tone, 0.45)
            BenchText {
                id: repLabel
                anchors.centerIn: parent
                theme: toast.theme
                code: true
                font.pixelSize: 10
                font.bold: true
                color: toast.tone
                text: "×" + toast.repeatCount
            }
        }
        AbstractButton {
            visible: toast.level === "ERR" || toast.level === "WRN"
            implicitWidth: logLink.implicitWidth + 10
            implicitHeight: 22
            hoverEnabled: true
            Accessible.name: "查看日志"
            background: Rectangle {
                radius: 4
                color: parent.hovered ? Qt.alpha(toast.tone, 0.14) : "transparent"
            }
            contentItem: BenchText {
                id: logLink
                anchors.centerIn: parent
                theme: toast.theme
                text: "日志"
                font.pixelSize: 11
                font.weight: Font.DemiBold
                color: toast.tone
            }
            onClicked: { toast.dismiss(); toast.openLogs() }
        }
        AbstractButton {
            implicitWidth: 22
            implicitHeight: 22
            hoverEnabled: true
            Accessible.name: "关闭提示"
            background: Rectangle {
                radius: 4
                color: parent.hovered ? toast.theme.elevated : "transparent"
            }
            contentItem: Glyph { anchors.centerIn: parent; name: "close"; size: 12; color: toast.theme.muted }
            onClicked: toast.dismiss()
        }
    }
}
