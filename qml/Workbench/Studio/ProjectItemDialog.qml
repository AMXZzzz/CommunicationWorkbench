pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Dialog {
    id: dlg
    required property var studio
    property string action
    property string parentKey
    property var node: null
    readonly property bool deleting: action==="delete"
    readonly property bool folder: action==="folder" || !!node?.folder
    readonly property bool project: action==="project"
    anchors.centerIn:parent
    modal:true
    width:420
    padding:22
    background:Rectangle {color:"#23262c";radius:6;border.color:"#494f59"}
    function showFor(mode,parentId,item) {
        action=mode
        parentKey=parentId || ""
        node=item || null
        nameField.text=action==="rename" ? node.name : ""
        warning.visible=false
        open()
    }
    onOpened:if(!deleting) {
        nameField.forceActiveFocus()
        nameField.select(0,nameField.text.length-(folder || action!=="rename"?0:3))
    }
    function submit() {
        const name=nameField.text.trim()
        let ok=true
        if (deleting) studio.book.remove(node.key)
        else if (project) ok=studio.addDraft(name)
        else if (action==="rename") ok=studio.book.rename(node.key,name)
        else {
            const key=studio.book.create(parentKey,name,folder)
            ok=!!key
            if (ok) studio.revealItem(key)
        }
        if (!ok) { warning.visible=true;return }
        close()
        studio.codePane?.editor.forceActiveFocus()
    }
    contentItem:ColumnLayout {
        spacing:14
        Ink {
            text:dlg.project?"新建扩展工程":dlg.deleting?"从草稿删除"+(dlg.folder?"文件夹及内容":"文件"):
                dlg.action==="rename"?"重命名":dlg.folder?"新建文件夹":"新建代码文件"
            font.pixelSize:17;font.bold:true
        }
        Ink {
            Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone
            text:dlg.project?"项目名将用作入口类名。":dlg.studio.book.path(dlg.deleting?dlg.node.key:dlg.parentKey)
            color:"#a9c9ed"
        }
        TextField {
            id:nameField;objectName:"studioItemName";visible:!dlg.deleting
            Layout.fillWidth:true;selectByMouse:true;color:"white"
            maximumLength:dlg.project?32:83
            placeholderText:dlg.project?"例如 Inspection":dlg.folder?"例如 Services":"例如 AlarmService.cs"
            placeholderTextColor:"#939fb5"
            background: Rectangle {color:"#16181c";border.color:"#468ddb";radius:4}
            onAccepted:dlg.submit()
        }
        Ink {
            Layout.fillWidth:true;visible:dlg.deleting || dlg.action==="rename"
            text:dlg.deleting?"包含尚未保存的修改，删除后无法撤销。":"仅修改名称，代码中的类名和引用保持不变。"
            color:dlg.deleting?"#ff9c8b":"#b2bac9";font.pixelSize:12
        }
        Ink {
            id:warning;visible:false;color:"#ff9c8b";font.pixelSize:12
            text:dlg.project?"请输入未占用的英文标识符。":"名称无效或当前文件夹中已有同名项。"
        }
        RowLayout {
            Item {Layout.fillWidth:true}
            Tool {text:"取消";onClicked:dlg.close()}
            Tool {text:dlg.deleting?"确认删除":dlg.action==="rename"?"确定":"创建"
                objectName:"studioConfirmItem";primary:!dlg.deleting;tint:"#ff998c";onClicked:dlg.submit()}
        }
    }
}
