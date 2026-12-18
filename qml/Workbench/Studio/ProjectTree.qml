pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Workbench.Primitives

ListView {
    id: tree
    objectName:"studioProjectTree"
    readonly property alias projectMenu:options
    required property var studio
    readonly property var book: studio.book
    property string selection: ""
    property var menuNode: null
    readonly property string parentKey: {
        const node=book.find(selection) || book.file
        return node ? (node.folder ? node.key : node.parentKey) : "p0"
    }
    function reveal(key) {
        selection=key
        const i=book.rows.findIndex(row=>row.node.key===key)
        if (i>=0) positionViewAtIndex(i,ListView.Contain)
    }
    Connections {
        target:tree.book
        function onActivated(key) { tree.reveal(key) }
    }
    clip:true
    model:book.rows
    boundsBehavior:Flickable.StopAtBounds
    ScrollBar.vertical:ScrollBar {}
    delegate: Rectangle {
        id: item
        required property var modelData
        readonly property var node: modelData.node
        readonly property bool project: !node.parentKey
        readonly property bool expanded: tree.book.expanded.includes(node.key)
        readonly property bool active: node.key===tree.book.active
        readonly property bool hovered: hover.hovered || tree.selection===node.key
        objectName:"studioNode_"+node.key
        width:tree.width
        readonly property string phase:tree.studio.engine.status(tree.studio.projects[node.project].id)
        height:project?(expanded?60:34):27
        color:active?"#224362":hovered?"#292e37":"transparent"
        HoverHandler { id:hover }
        Rectangle {visible:item.active;width:2;height:parent.height;color:"#55aaff"}
        RowLayout {
            anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;height:item.project?34:27
            anchors.leftMargin:8+item.modelData.depth*15
            anchors.rightMargin:6
            spacing:5
            Glyph {visible:item.node.folder;name:item.expanded?"down":"chevron";color:"#aeb8c9";size:13}
            Glyph {visible:item.node.folder;name:item.project?"workspace":"folder";size:15;color:item.project?"#8abdff":"#e8bb71"}
            Ink {visible:!item.node.folder;text:"C#";color:"#6bd5a0";mono:true;font.bold:true;Layout.leftMargin:13}
            Ink {
                text:item.project?tree.studio.info(item.node.project).name:item.node.name
                font.pixelSize:item.project?13:12
                font.bold:item.project
                Layout.fillWidth:true
                elide:Text.ElideMiddle
                color:item.active?"white":"#d8deea"
            }
            Ink {visible:!item.node.folder && tree.book.dirty.includes(item.node.key);text:"●";color:"#aaccf6";font.pixelSize:9}
            Tool {
                visible:item.node.folder && item.hovered
                glyph:"add";hint:"新建代码文件";iconSize:14
                implicitWidth:22;height:24
                onClicked:tree.studio.newFile(item.node.key)
            }
            Ink {
                visible:item.project; text:(item.phase==="未启用"?"○ ":"● ")+item.phase
                color:item.phase==="运行中"?"#65d7a5":item.phase==="失败"?"#ff9393":item.phase==="未启用"?"#939eae":"#ecc472";font.pixelSize:11
            }
        }
        Row {
            visible:item.project && item.expanded; x:26; y:36;spacing:8
            Ink {text:"C#";mono:true;font.bold:true;color:"#6bd5a0"}
            Ink {text:tree.studio.projects[item.node.project].id+".csproj";mono:true;color:"#abc0d8";width:item.width-58;elide:Text.ElideMiddle}
        }
        TapHandler {
            onTapped:point=>{
                if (item.node.folder) {
                    if (item.hovered && point.position.x >= item.width-(item.project?96:32)) return
                    tree.selection=item.node.key
                    tree.book.toggle(item.node.key)
                } else tree.book.open(item.node.key)
            }
        }
        TapHandler {
            acceptedButtons:Qt.RightButton
            onTapped:point=>{
                tree.menuNode=item.node
                tree.selection=item.node.key
                const pos=item.mapToItem(tree,point.position.x,point.position.y)
                options.popup(tree,pos.x,pos.y)
            }
        }
        ToolTip.visible:hover.hovered && !options.opened
        ToolTip.delay:1000
        ToolTip.text:tree.studio.projects[node.project].id+'.sln / '+tree.book.path(node.key)
    }
    Menu {
        id:options
        objectName:"projectMenu"
        width:198;padding:4
        readonly property var node:tree.menuNode
        readonly property bool project:!!node && !node.parentKey
        readonly property bool active:project && tree.studio.enabledIds.includes(tree.studio.projects[node.project].id)
        background:Rectangle {color:"#22252b";border.color:"#494f5a";radius:5}
        StudioAction {
            visible:options.project;enabled:visible && !tree.studio.workspace.transientPreview && !tree.studio.loadFailed && tree.studio.engine.status(tree.studio.projects[options.node.project].id)!=="停止中"
            objectName:"toggleProject"
            text:options.active?"停用":"启用"
            ink:options.active?"#ffb29f":"#76dfab"
            onTriggered:tree.studio.toggleProject(options.node.project)
        }
        StudioAction {text:"任务属性与授权";visible:options.project;enabled:visible;onTriggered:tree.studio.editInfo(options.node.project)}
        StudioAction {text:"新建代码文件";onTriggered:tree.studio.newFile(tree.parentKey)}
        StudioAction {text:"新建文件夹";onTriggered:tree.studio.newFile(tree.parentKey,true)}
        StudioAction {text:"导出解决方案 (.sln)";visible:options.project;enabled:visible;onTriggered:tree.studio.chooseDestination(options.node.project)}
        StudioAction {text:"重命名";visible:!options.project;enabled:visible;onTriggered:tree.studio.renameItem(options.node)}
        StudioAction {text:"删除";visible:!options.project;enabled:visible;ink:"#ffa69c";onTriggered:tree.studio.deleteItem(options.node)}
    }
}
