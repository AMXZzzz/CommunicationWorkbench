pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

Rectangle {
    id:bar
    required property var studio
    readonly property var book:studio.book
    color:"#17181c"
    implicitHeight:39
    function reveal() {
        const index=book.tabIndex(book.active)
        if (index>=0) view.positionViewAtIndex(index,ListView.Contain)
    }
    Connections {
        target:bar.book
        function onActivated(key){ Qt.callLater(bar.reveal) }
    }
    RowLayout {
        anchors.fill:parent;spacing:0
        ListView {
            id:view
            Layout.fillWidth:true;Layout.fillHeight:true
            orientation:ListView.Horizontal
            clip:true
            model:bar.book.tabs
            boundsBehavior:Flickable.StopAtBounds
            onWidthChanged:Qt.callLater(bar.reveal)
            ScrollBar.horizontal:ScrollBar {height:4}
            delegate: Rectangle {
                id:tab
                required property string fileKey
                readonly property var node:bar.book.find(fileKey)
                readonly property bool selected:fileKey===bar.book.active
                readonly property bool duplicate:bar.book.nodes.filter(n=>!n.folder && n.name===node?.name).length>1
                height:view.height
                width:Math.min(tabName.implicitWidth+74,235)
                color:selected?"#1e1f23":hover.hovered?"#25272d":"transparent"
                HoverHandler {id:hover}
                TapHandler {onTapped:p=>{if (p.position.x<tab.width-28)bar.book.open(tab.fileKey)}}
                TapHandler {acceptedButtons:Qt.MiddleButton;onTapped:bar.book.close(tab.fileKey)}
                Rectangle {width:parent.width;height:2;color:"#399bff";visible:tab.selected}
                Rectangle {anchors.right:parent.right;width:1;height:parent.height;color:"#34363d"}
                ToolTip.visible:hover.hovered
                ToolTip.delay:650
                ToolTip.text:bar.book.path(fileKey)
                RowLayout {
                    anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:3;spacing:7
                    Ink {text:"C#";mono:true;color:"#6bd5a0";font.bold:true}
                    Ink {
                        id:tabName
                        Layout.fillWidth:true
                        text:(tab.node?.name || "")+(tab.duplicate?"  ·  "+(bar.book.find(tab.node?.parentKey)?.name || ""):"")
                        color:tab.selected?"white":"#b2bac9";font.pixelSize:12;elide:Text.ElideMiddle
                    }
                    Tool {
                        implicitWidth:23;implicitHeight:24;iconSize:13
                        text:bar.book.dirty.includes(tab.fileKey) && !hovered?"●":""
                        glyph:text?"":"close"
                        hint:"关闭标签，保留草稿"
                        onClicked:bar.book.close(tab.fileKey)
                    }
                }
            }
        }
    }
}
