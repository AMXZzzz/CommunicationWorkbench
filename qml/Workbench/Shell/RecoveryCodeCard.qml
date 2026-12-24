pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives

ColumnLayout {
    id:card
    required property var theme
    required property string account
    required property string title
    property string doneText:"完成"
    property string code:""
    property bool revealed:false
    property bool copied:false
    readonly property bool active:code.length>0
    visible:active
    spacing:12
    signal done()
    function clear(){
        code=""
        revealed=false
        copied=false
    }
    function present(value){
        clear()
        code=value
        reveal.forceActiveFocus()
    }
    component Label:Text {
        Layout.fillWidth:true
        wrapMode:Text.Wrap
        textFormat:Text.PlainText
        font.family:card.theme.font
        font.pixelSize:13
        color:card.theme.ink
    }
    Label { text:card.title;font.pixelSize:19;font.bold:true }
    Label {
        text:"请单独保存「"+card.account+"」的一次性恢复码。忘记密码时可以用它重置密码。"
        color:card.theme.muted
    }
    Rectangle {
        Layout.fillWidth:true
        implicitHeight:Math.max(58,display.implicitHeight+24)
        color:card.theme.recessed
        radius:7
        border.color:card.theme.borderStrong
        TextEdit {
            id:display
            objectName:"recoveryDisplay"
            anchors.centerIn:parent
            width:parent.width-20
            text:card.revealed?card.code:"••••  ••••  ••••  ••••"
            readOnly:true
            selectByMouse:card.revealed
            textFormat:TextEdit.PlainText
            horizontalAlignment:TextEdit.AlignHCenter
            wrapMode:TextEdit.Wrap
            font.family:card.theme.mono
            font.pixelSize:14
            color:card.theme.accentInk
            Accessible.name:"一次性恢复码"
        }
    }
    RowLayout {
        Layout.fillWidth:true
        ShellButton {
            id:reveal;objectName:"revealRecoveryCode";theme:card.theme
            text:card.revealed?"隐藏恢复码":"显示恢复码"
            onClicked:card.revealed=!card.revealed
        }
        ShellButton {
            objectName:"copyRecoveryCode";theme:card.theme;visible:card.revealed
            text:card.copied?"已复制":"复制"
            onClicked:{display.selectAll();display.copy();display.deselect();card.copied=true}
        }
    }
    Label {
        text:"关闭后无法再查看。需要时可登录后从头像菜单重新生成，旧码随即失效。"
        color:card.theme.muted
    }
    ShellButton {
        objectName:"finishRecoveryCode";theme:card.theme;primary:true
        Layout.fillWidth:true;Layout.preferredHeight:38;text:card.doneText
        onClicked:card.done()
    }
}
