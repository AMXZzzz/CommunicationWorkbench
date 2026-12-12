import QtQuick

Item {
    id: link
    required property color ink
    property bool dashed: false
    property real phase: 0
    implicitHeight: 14
    Item {
        anchors { left:parent.left; right:parent.right; verticalCenter:parent.verticalCenter; leftMargin:3; rightMargin:6 }
        height:2; clip:true
        Rectangle { visible:!link.dashed; width:parent.width; height:1.5; radius:.75; color:link.ink }
        Row {
            visible:link.dashed; spacing:3; x:link.phase-7
            Repeater { model:Math.ceil(link.width/7)+1; Rectangle {width:4; height:1.5; radius:.75; color:link.ink} }
        }
    }
    Glyph { anchors.right:parent.right; anchors.rightMargin:1; anchors.verticalCenter:parent.verticalCenter; name:"right"; size:12; color:link.ink }
}
