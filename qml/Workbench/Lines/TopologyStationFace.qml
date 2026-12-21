pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Mes
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: face
    required property var theme
    required property int stationIndex
    required property string stationName
    required property string protocol
    required property var bindingStates
    required property var alarms
    required property bool selected
    required property bool hovered
    required property bool dragging
    required property bool focused
    required property bool inViewport
    signal editPoint(string role)

    readonly property int boundCount: bindingStates.filter(s=>s==="bound").length
    readonly property bool hasAlarm: alarms.length > 0
    readonly property bool highlighted: selected || dragging || focused
    readonly property color alarmInk: alarmBadge.ink
    readonly property color protocolInk: theme.protocolColor(protocol)
    function roleAt(source, x, y) {
        const p = source.mapToItem(ports, x, y)
        return ports.childAt(p.x, p.y)?.roleKey || ""
    }
    color: highlighted ? Qt.tint(theme.surface, Qt.alpha(theme.accent, .105))
         : hovered ? theme.elevated : theme.surface
    radius: Math.min(11, theme.panelRadius + 3)
    border.color: highlighted ? theme.accentInk : hasAlarm ? alarmInk : hovered ? theme.borderStrong : theme.line
    border.width: highlighted ? 2 : theme.frameWidth
    Behavior on color { enabled:face.theme.motionEnabled; ColorAnimation { duration:face.theme.feedbackDuration } }
    Behavior on border.color { enabled:face.theme.motionEnabled; ColorAnimation { duration:face.theme.feedbackDuration } }
    Component.onCompleted: if (visible && inViewport && theme.motionEnabled) appear.start()
    NumberAnimation { id:appear; target:face; property:"opacity"; from:.3; to:1; duration:180; easing.type:Easing.OutCubic }

    Rectangle {
        anchors.fill: parent; anchors.margins: -2; z: -1; radius: face.radius + 2
        visible: face.highlighted || face.hasAlarm
        color: "transparent"; border.width: 2
        border.color: Qt.alpha(face.hasAlarm ? face.alarmInk : face.theme.accent, .18)
    }
    Rectangle {
        id: head
        anchors { left:parent.left; top:parent.top; right:parent.right; margins:face.border.width }
        height: 35
        topLeftRadius: face.radius - face.border.width; topRightRadius: topLeftRadius
        readonly property color baseColor: Qt.tint(face.theme.surface, Qt.alpha(face.theme.recessed,.58))
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position:0; color:face.hasAlarm ? Qt.tint(head.baseColor, Qt.alpha(face.alarmInk,.20))
                : face.highlighted ? Qt.tint(head.baseColor, Qt.alpha(face.theme.accent,.25)) : head.baseColor }
            GradientStop { position:.78; color:head.baseColor }
        }
        Rectangle { anchors.bottom:parent.bottom; width:parent.width; height:1; color:face.hasAlarm ? Qt.alpha(face.alarmInk,.38) : face.highlighted ? Qt.alpha(face.theme.accentInk,.33) : face.theme.line }
        RowLayout {
            anchors.fill:parent; anchors.leftMargin:8; anchors.rightMargin:8; spacing:5
            Glyph { objectName:"lineDrag"+face.stationIndex; name:"grip"; size:14; color:face.hovered?face.theme.ink:face.theme.dim }
            Rectangle {
                id: led; implicitWidth:3; implicitHeight:16; radius:1.5; color:face.hasAlarm?face.alarmInk:face.protocolInk
                Rectangle { z:-1; anchors.fill:parent; anchors.margins:-2; radius:3; color:Qt.alpha(led.color,.12) }
            }
            Rectangle {
                implicitWidth:Math.max(29,ordinal.implicitWidth+12); implicitHeight:19; radius:4
                color:face.highlighted?face.theme.accent:face.theme.recessed
                border.color:face.highlighted?face.theme.accentInk:face.theme.borderStrong
                BenchText { id:ordinal; anchors.centerIn:parent; theme:face.theme; code:true
                    text:String(face.stationIndex+1).padStart(2,"0"); font.weight:Font.Bold; font.pixelSize:12
                    color:face.highlighted?face.theme.accentText:face.theme.ink }
            }
            Item { Layout.fillWidth:true }
            StationAlarmBadge {
                id:alarmBadge; objectName:"lineActiveAlarm"+face.stationIndex; theme:face.theme; alarms:face.alarms
                animate:face.inViewport && !face.dragging
                Layout.preferredWidth:Math.min(implicitWidth,head.width-88,144)
            }
        }
    }
    Column {
        anchors { left:parent.left; right:parent.right; leftMargin:14; rightMargin:14; top:head.bottom; topMargin:10 }
        spacing:5
        BenchText {
            width:parent.width; theme:face.theme; text:face.stationName; font.pixelSize:16; font.weight:Font.Bold
            HoverHandler { id:nameHover; blocking:false }
            ToolTip.visible:truncated && nameHover.hovered && !face.dragging; ToolTip.delay:450; ToolTip.text:text
        }
        RowLayout {
            width:parent.width; spacing:5
            Glyph { name:"ports"; size:13; color:face.theme.dim }
            Rectangle { implicitWidth:6; implicitHeight:6; radius:3; color:face.protocolInk }
            BenchText { objectName:"lineProtocol"+face.stationIndex; Layout.fillWidth:true; Layout.minimumWidth:0
                theme:face.theme; text:face.protocol; secondary:true; code:true
                HoverHandler { id:protocolHover; blocking:false }
                ToolTip.visible:truncated && protocolHover.hovered && !face.dragging; ToolTip.delay:450; ToolTip.text:text }
        }
    }
    Rectangle {
        anchors { left:parent.left; right:parent.right; bottom:parent.bottom; margins:face.border.width }
        height:45; bottomLeftRadius:face.radius-face.border.width; bottomRightRadius:bottomLeftRadius
        color:Qt.tint(face.theme.surface, Qt.alpha(face.theme.recessed,.78))
        Rectangle { width:parent.width; height:1; color:face.theme.line }
        RowLayout {
            id:ports
            anchors.fill:parent; anchors.leftMargin:8; anchors.rightMargin:8; spacing:5
            Repeater {
                model:4
                Rectangle {
                    id:port
                    required property int index
                    readonly property string roleKey:["state","start","stop","reset"][index]
                    readonly property string label:["状态","启动","停止","复位"][index]
                    readonly property bool bound:face.bindingStates[index]==="bound"
                    readonly property bool invalid:face.bindingStates[index]==="invalid"
                    readonly property color ink:invalid?face.theme.amber:!bound?face.theme.muted:
                        [face.theme.dark?"#50bef0":"#006b95",face.theme.okInk,face.theme.red,face.theme.amber][index]
                    objectName:"line"+["State","Start","Stop","Reset"][index]+"Binding"+face.stationIndex
                    Layout.fillWidth:true; Layout.preferredWidth:1; Layout.minimumWidth:0; implicitHeight:28
                    radius:5; color:Qt.alpha(ink,bound ? .13 : chipHover.hovered ? .08 : .025)
                    border.color:bound?Qt.alpha(ink,.53):"transparent"
                    DashedOutline { anchors.fill:parent; visible:!port.bound; corner:port.radius
                        ink:port.invalid || chipHover.hovered?port.ink:face.theme.borderStrong }
                    Row {
                        anchors.centerIn:parent; spacing:3
                        Glyph { anchors.verticalCenter:parent.verticalCenter; name:["brand","start","stop","refresh"][port.index]
                            size:11; color:port.ink; opacity:port.bound?1:.72 }
                        BenchText { theme:face.theme; text:port.label; font.pixelSize:11
                            color:port.bound || chipHover.hovered ? face.theme.ink : face.theme.muted }
                    }
                    Rectangle { anchors { top:parent.top; right:parent.right; margins:3 }
                        width:5; height:5; radius:2.5; color:port.bound?port.ink:"transparent"
                        border.color:port.ink }
                    Accessible.role:Accessible.Button; Accessible.name:label+"点位"+(bound?"已绑定":invalid?"已失效":"未绑定，可选")+"，选择变量"
                    Accessible.onPressAction:face.editPoint(roleKey)
                    HoverHandler { id:chipHover; blocking:false; cursorShape:face.dragging?Qt.ClosedHandCursor:Qt.PointingHandCursor }
                    ToolTip.visible:chipHover.hovered && !face.dragging; ToolTip.delay:450; ToolTip.text:Accessible.name
                }
            }
        }
    }
}
