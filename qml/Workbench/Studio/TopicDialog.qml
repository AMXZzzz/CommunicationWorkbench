pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "StudioCatalog.js" as Catalog

Dialog {
    id:dlg
    objectName:"topicDialog"
    required property var studio
    property string error:""
    modal:true;anchors.centerIn:parent;padding:18
    width:Math.min(850,studio.width-44);height:Math.min(500,studio.height-42)
    background:Rectangle {color:"#1b2533";border.color:"#44536a";radius:7}
    ListModel {id:draft}
    function edit() {
        draft.clear()
        for(const t of studio.topics)draft.append(t)
        error=""
        open()
    }
    function apply() {
        const rows=[]
        for(let i=0;i<draft.count;++i){
            const t=draft.get(i)
            rows.push({name:t.name.trim(),type:t.type,note:t.note.trim()})
        }
        error=studio.updateTopics(rows)
        if(!error)close()
    }
    component Field:TextField {
        implicitHeight:33;selectByMouse:true
        color:"white";placeholderTextColor:"#9099ad"
        background:Rectangle {color:"#111a25";border.color:parent.activeFocus?"#449fff":"#374659";radius:4}
    }
    contentItem:ColumnLayout {
        spacing:10
        RowLayout {
            Ink {text:"事件定义";font.pixelSize:17;font.bold:true}
            Ink {text:"所有扩展工程共用";color:"#9fb5ce";Layout.fillWidth:true}
            Tool {objectName:"addTopic";text:"＋ 添加事件";selected:true
                onClicked:{
                    draft.append({name:"",type:"string",note:""})
                    rows.currentIndex=draft.count-1
                    rows.positionViewAtEnd()
                    if(rows.currentItem)rows.currentItem.focusName()
                }}
        }
        Ink {text:"在 C# 中输入 Topics. 选择事件，使用 Publish 发布、Subscribe 订阅。";color:"#b0c7e0"}
        RowLayout {
            spacing:8
            Ink {text:"事件名称";Layout.preferredWidth:155}
            Ink {text:"数据类型";Layout.preferredWidth:108}
            Ink {text:"说明  ·  在 VS Code 补全和悬停时显示";Layout.fillWidth:true}
        }
        ListView {
            id:rows
            Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:6
            model:draft
            ScrollBar.vertical:ScrollBar {}
            delegate:RowLayout {
                id:row
                required property string name
                required property string type
                required property string note
                required property int index
                width:rows.width-14;spacing:8
                function focusName(){nameField.forceActiveFocus()}
                Field {id:nameField;objectName:"topicName"+row.index;Layout.preferredWidth:155
                    text:row.name;maximumLength:64;placeholderText:"例如  扫码完成"
                    onTextEdited:draft.setProperty(row.index,"name",text)}
                ComboBox {objectName:"topicType"+row.index;Layout.preferredWidth:108;implicitHeight:33
                    model:Catalog.topicTypes;currentIndex:Catalog.topicTypes.indexOf(row.type)
                    onActivated:i=>draft.setProperty(row.index,"type",Catalog.topicTypes[i])}
                Field {objectName:"topicNote"+row.index;Layout.fillWidth:true;maximumLength:256
                    text:row.note;placeholderText:"数据的含义、单位或取值"
                    onTextEdited:draft.setProperty(row.index,"note",text)}
                Tool {text:"删除";tint:"#ff9a9e";onClicked:draft.remove(row.index)}
            }
        }
        Ink {Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone;font.pixelSize:12
            color:dlg.error?"#ff989c":"#a1b7cf"
            text:dlg.error||"修改名称或类型后，请同步修改调用代码。增删事件或修改名称、类型后需重新编译并按需授权。"}
        RowLayout {
            Item {Layout.fillWidth:true}
            Tool {text:"取消";onClicked:dlg.close()}
            Tool {objectName:"saveTopics";text:"保存并同步";primary:true;onClicked:dlg.apply()}
        }
    }
}
