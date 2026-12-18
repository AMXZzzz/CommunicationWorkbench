pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Dialog {
    id:dlg
    required property var studio
    property int projectIndex:0
    readonly property var project:studio.projects[projectIndex]
    modal:true;anchors.centerIn:parent;width:436;padding:20
    background:Rectangle {color:"#21242b";border.color:"#494f59";radius:6}
    function edit(index) {
        projectIndex=index
        const p=studio.info(index)
        titleField.text=p.name;purpose.text=p.purpose;author.text=p.author;version.text=p.version
        grant.checked=!!p.approved
        open()
        titleField.forceActiveFocus()
    }
    component Field:TextField {
        Layout.fillWidth:true;implicitHeight:33;maximumLength:60;selectByMouse:true
        color:"white";placeholderTextColor:"#9099ad"
        background:Rectangle {color:"#17191e";border.color:parent.activeFocus?"#449fff":"#464b56";radius:4}
    }
    contentItem:ColumnLayout {
        spacing:10
        Ink {text:"任务属性  ·  "+dlg.project.id+".sln";font.pixelSize:16;font.bold:true}
        GridLayout {
            columns:2;rowSpacing:8;columnSpacing:12;Layout.fillWidth:true
            Ink {text:"任务名称"} Field {id:titleField;maximumLength:32}
            Ink {text:"运行用途"} Field {id:purpose;maximumLength:160;placeholderText:"例如  采集入料条码并上传 MES"}
            Ink {text:"负责人"} Field {id:author;placeholderText:"作者或维护人"}
            Ink {text:"版本"} Field {id:version;maximumLength:32;placeholderText:"例如  1.0.0"}
        }
        CheckBox {
            id:grant
            text:"允许现场人员启停此版本"
            palette.windowText:"#e4e9f4"
        }
        Ink {Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone;color:"#9fb5ce";font.pixelSize:12
            text:"授权仅对当前源码和设备绑定有效。保存后现场可直接启停，无法打开源码。更改源码或绑定后需重新授权。"}
        RowLayout {
            Layout.fillWidth:true
            Item {Layout.fillWidth:true}
            Tool {text:"取消";onClicked:dlg.close()}
            Tool {text:"保存属性";primary:true;enabled:!!titleField.text.trim() && (!grant.checked || !!purpose.text.trim())
                onClicked:{
                    dlg.studio.updateInfo(dlg.projectIndex,{name:titleField.text.trim(),purpose:purpose.text.trim(),
                        author:author.text.trim(),version:version.text.trim(),approved:grant.checked?dlg.studio.engine.hashFor(dlg.projectIndex):""})
                    dlg.close()
                }
            }
        }
    }
}
