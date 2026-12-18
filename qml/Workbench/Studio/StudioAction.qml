pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives

MenuItem {
    id: action
    property color ink:"#dce2ec"
    property string glyph:""
    property string hint:""
    implicitHeight:visible?31:0
    arrow:Item {}
    contentItem:RowLayout {
        spacing:8
        opacity:action.enabled?1:0.45
        Glyph {visible:!!action.glyph;name:action.glyph;size:15;color:"#9acbff"}
        Ink {text:action.text;color:action.ink;Layout.fillWidth:true;leftPadding:action.glyph?0:6}
        Ink {visible:!!action.hint;text:action.hint;mono:true;font.pixelSize:12;color:"#b5c4d6"}
        Glyph {visible:!!action.subMenu;name:"chevron";size:14;color:"#c7d7e9"}
    }
    background:Rectangle {color:action.highlighted?"#154c79":"transparent";radius:3}
}
