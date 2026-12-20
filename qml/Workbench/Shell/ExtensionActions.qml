pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives

ShellButton {
    id:button
    required property var bridge
    property bool compact:false
    readonly property var request:bridge?.prompt||null
    readonly property var entries:(bridge?.actions||[]).map(a=>({
        key:a.key,id:a.id,project:a.worker.id,busy:a.busy,title:a.title,section:a.worker.id+(a.group?"  /  "+a.group:"  /  快捷操作")
    })).sort((a,b)=>a.section.localeCompare(b.section) || a.key-b.key)
    objectName:"extensionMenuButton"
    visible:entries.length>0
    text:compact?"扩展":"扩展操作"
    glyph:"down"
    selected:menu.visible
    onClicked:menu.open()
    onVisibleChanged:if(!visible)menu.close()
    onRequestChanged:{
        if(request)dialog.open()
        else dialog.close()
    }
    component Caption:Text {
        textFormat:Text.PlainText
        font.family:button.theme.font
        font.pixelSize:13
        color:button.theme.ink
        elide:Text.ElideRight
    }
    Popup {
        id:menu
        objectName:"extensionMenu"
        x:button.width-width;y:button.height+7
        width:302;height:Math.min(432,list.contentHeight+20)
        padding:10;margins:8;focus:true
        background:Rectangle{color:button.theme.surface;border.color:button.theme.borderStrong;radius:8}
        contentItem:ListView {
            id:list;clip:true
            model:button.entries
            ScrollBar.vertical:ScrollBar {}
            section.property:"section"
            section.delegate:Caption {
                required property string section
                width:list.width-8;height:31;leftPadding:9;verticalAlignment:Text.AlignVCenter
                text:section;font.pixelSize:12;color:button.theme.muted
            }
            delegate:AbstractButton {
                id:item
                required property var modelData
                readonly property var command:modelData
                objectName:"extensionItem_"+command.project+"_"+command.id
                width:list.width-8;height:36
                leftPadding:10;rightPadding:10;hoverEnabled:true
                enabled:!!button.bridge?.enabled(command)
                text:command.title
                Accessible.name:text
                contentItem:Caption {
                    verticalAlignment:Text.AlignVCenter
                    color:item.enabled?button.theme.ink:button.theme.dim
                    text:item.text+(item.command.busy?"  ·  执行中":"")
                }
                background:Rectangle {
                    radius:5;color:item.hovered || item.visualFocus?button.theme.accentSoft:"transparent"
                }
                onClicked:{menu.close();button.bridge.trigger(command)}
            }
        }
    }
    Popup {
        id:dialog
        objectName:"extensionDialog"
        parent:Overlay.overlay;anchors.centerIn:parent
        width:Math.min(510,(parent?.width||550)-36)
        height:form.implicitHeight+40
        padding:20;modal:true;focus:true;z:100
        closePolicy:Popup.CloseOnEscape
        onClosed:if(button.request && !visible)button.bridge.answer(false)
        background:Rectangle{radius:9;color:button.theme.surface;border.color:button.theme.borderStrong}
        contentItem:ColumnLayout {
            id:form;spacing:14
            Caption {
                Layout.fillWidth:true
                text:(button.request?.kind==="field"?"现场下发":"扩展消息")+"  /  "+(button.request?.worker.id||"")
                color:button.theme.accentInk;font.weight:Font.DemiBold
            }
            Caption {
                Layout.fillWidth:true;font.pixelSize:18;font.bold:true
                text:button.request?.title||""
            }
            Flickable {
                Layout.fillWidth:true
                implicitHeight:Math.min(body.implicitHeight,Math.max(70,(dialog.parent?.height||600)-220))
                clip:true;contentHeight:body.implicitHeight
                ScrollBar.vertical:ScrollBar {}
                Caption {
                    id:body;width:parent.width-12
                    text:button.request?.message||""
                    wrapMode:Text.Wrap;elide:Text.ElideNone;lineHeight:1.35
                }
            }
            RowLayout {
                Layout.fillWidth:true;spacing:8
                Item {Layout.fillWidth:true}
                ShellButton {
                    objectName:"extensionCancel";text:"取消";theme:button.theme
                    visible:button.request?.kind!=="message"
                    onClicked:button.bridge.answer(false)
                }
                ShellButton {
                    objectName:"extensionAccept";theme:button.theme;primary:true
                    text:button.request?.kind==="field"?"确认下发":button.request?.kind==="message"?"关闭":"确认"
                    enabled:!!button.bridge?.allowed
                    onClicked:button.bridge.answer(true)
                }
            }
        }
    }
}
