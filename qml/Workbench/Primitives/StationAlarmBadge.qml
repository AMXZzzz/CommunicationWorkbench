import QtQuick
import QtQuick.Controls

Rectangle {
    id: badge
    required property var theme
    required property var alarms
    property bool animate: true
    property bool interactive: false
    property bool countOnly: false
    signal activated()
    readonly property color ink: alarms[0]?.severity === "warning" ? theme.amber
                               : alarms[0]?.severity === "info" ? theme.accentInk : theme.red
    readonly property string summary: (alarms[0]?.name || "") + (alarms.length>1 ? " +" + (alarms.length-1) : "")
    readonly property string details: alarms.map(a => (a.code ? a.code+" · " : "")+a.name
        +(a.ackedAt?"（已确认）":"")+(a.waiting?"（等待新采样）":"")).join("\n")
    visible: alarms.length>0
    implicitWidth: label.implicitWidth+24; implicitHeight:21
    radius:5; color:Qt.alpha(ink,.13); border.color:activeFocus?theme.ink:Qt.alpha(ink,.50)
    transformOrigin:Item.Right; scale:alarms.length ? 1 : .87
    Behavior on scale { enabled:badge.theme.motionEnabled && badge.animate; NumberAnimation {duration:200;easing.type:Easing.OutCubic} }
    activeFocusOnTab:interactive
    Accessible.role:interactive ? Accessible.Button : Accessible.StaticText
    Accessible.name:details
    Accessible.onPressAction:if(interactive)activated()
    Keys.onPressed:event=>{
        if (interactive && [Qt.Key_Return,Qt.Key_Enter,Qt.Key_Space].includes(event.key)) {activated();event.accepted=true}
    }
    Rectangle {
        anchors.left:parent.left; anchors.leftMargin:7; anchors.verticalCenter:parent.verticalCenter
        width:6; height:6; radius:3; color:badge.ink
        Rectangle {
            id:ring; anchors.centerIn:parent; width:8; height:8; radius:4; color:"transparent"; border.color:badge.ink
            readonly property bool pulsing:visible && badge.animate && badge.theme.motionEnabled
            property real phase:0
            NumberAnimation on phase {from:0;to:1;duration:1500;loops:Animation.Infinite;running:ring.pulsing}
            opacity:pulsing ? .8*(1-phase) : 0; scale:1+phase
        }
    }
    BenchText { id:label; anchors {left:parent.left;right:parent.right;leftMargin:18;rightMargin:5;verticalCenter:parent.verticalCenter}
        theme:badge.theme; text:badge.countOnly ? badge.alarms.length+" 条" : badge.summary; color:badge.ink; font.pixelSize:11; font.weight:Font.DemiBold }
    HoverHandler {id:hover; blocking:false}
    TapHandler {enabled:badge.interactive; cursorShape:Qt.PointingHandCursor; onTapped:badge.activated()}
    ToolTip.visible: hover.hovered && badge.visible
    ToolTip.delay:380; ToolTip.text:details
}
