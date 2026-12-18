pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives
import "StudioCatalog.js" as Catalog

Rectangle {
    id:root
    required property var studio
    readonly property var device:studio.devices[studio.deviceIndex]?.row
    readonly property var point:studio.points[studio.pointIndex]?.row
    readonly property bool online:!!device?.online
    property int revision:0
    color:"#191b1f"
    Timer {
        running:root.visible && root.studio.visible
        interval:250; repeat:true; triggeredOnStart:true
        onTriggered:root.revision=root.studio.workspace.variables.readingRevision
    }
    function value(p,rev) {
        if (!online || !p || p.stale || p.error || p.access==="WO") return "—"
        return p.value === "" ? "—" : String(p.value ?? "—")
    }
    ColumnLayout {
        anchors.fill:parent;spacing:0
        RowLayout {
            Layout.fillWidth:true;Layout.preferredHeight:39;Layout.leftMargin:14;Layout.rightMargin:8
            Glyph {name:"monitor";color:"#89c6ff";size:16}
            Ink {text:"变量监视";Layout.fillWidth:true}
            Tool {glyph:"close";hint:"收起监视";onClicked:root.studio.showWatch=false}
        }
        Ink {visible:!root.device;Layout.fillWidth:true;Layout.margins:16;wrapMode:Text.Wrap;color:"#a9b5c7";text:"请先在现场工作区的「设备管理」添加设备。"}
        Rectangle {
            visible:!!root.device
            Layout.fillWidth:true;implicitHeight:75;color:"#22252b"
            ColumnLayout {
                anchors.fill:parent;anchors.margins:13;spacing:5
                RowLayout {
                    Ink {text:root.device?.name || "";font.pixelSize:15;font.bold:true;Layout.fillWidth:true}
                    Ink {text:root.online?"● 在线":"● 离线";color:root.online?"#71dcab":"#9aa7ba";font.pixelSize:12}
                }
                Ink {text:root.device ? root.device.protocol+" · "+root.device.endpoint:"";mono:true;Layout.fillWidth:true;color:"#9db6d5";font.pixelSize:12}
            }
        }
        RowLayout {
            visible:!!root.device;Layout.preferredHeight:34;Layout.leftMargin:14;Layout.rightMargin:14
            Ink {text:"变量名称";color:"#99a5b5";Layout.fillWidth:true;font.pixelSize:12}
            Ink {text:"缓存值";color:"#99a5b5";font.pixelSize:12}
        }
        ListView {
            id:view
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0
            model:root.studio.points
            clip:true
            ScrollBar.vertical: ScrollBar {}
            delegate: Rectangle {
                id:entry
                required property var modelData
                required property int index
                height:33;width:view.width
                color:root.studio.pointIndex===index?"#203d59":hover.hovered?"#282b33":"transparent"
                HoverHandler {id:hover}
                TapHandler {onTapped:root.studio.pointKey=entry.modelData.row.key}
                RowLayout {
                    anchors.fill:parent;anchors.leftMargin:14;anchors.rightMargin:14
                    Ink {text:entry.modelData.row.name;Layout.fillWidth:true}
                    Ink {text:root.value(entry.modelData.row,root.revision);color:"#aad4ff";mono:true;Layout.maximumWidth:view.width*0.46}
                }
            }
        }
        Rectangle {
            visible:!!root.point;Layout.fillWidth:true;implicitHeight:34;color:"#23262c"
            Ink {x:14;anchors.verticalCenter:parent.verticalCenter;text:"变量属性";font.bold:true;font.pixelSize:12}
        }
        ColumnLayout {
            Layout.fillWidth:true;Layout.margins:14;visible:!!root.point;spacing:8
            Ink {text:root.point?.name||"";font.pixelSize:16;font.bold:true;Layout.fillWidth:true}
            Ink {text:root.value(root.point,root.revision)+" "+(root.point?.unit||"");font.pixelSize:23;mono:true;color:"#91c8ff";Layout.fillWidth:true}
            Repeater {
                model:root.point ? [["数据类型",root.point.kind],["变量地址",root.point.address],["访问权限",Catalog.access[root.point.access]],["轮询周期",root.point.poll?root.point.period+" ms":"未开启"]] : []
                delegate: RowLayout {
                    required property var modelData
                    Layout.fillWidth:true
                    Ink {text:parent.modelData[0];color:"#9da7b6";font.pixelSize:12;Layout.fillWidth:true}
                    Ink {text:parent.modelData[1]||"—";Layout.maximumWidth:root.width*0.56}
                }
            }
            Tool {text:"插入变量引用";glyph:"add";primary:true;Layout.fillWidth:true;Layout.topMargin:6;onClicked:root.studio.insertPoint(root.studio.pointIndex)}
        }
    }
}
