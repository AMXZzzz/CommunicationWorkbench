pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Workbench.Primitives

Popup {
    id: page
    required property var theme
    required property var access
    signal authenticated(bool forStudio)
    property bool studioRequested:false
    readonly property bool setup: !access.configured
    width: Math.min(parent.width-36,416)
    height: Math.min(parent.height-36,form.implicitHeight+56)
    anchors.centerIn:parent
    modal:true
    focus:true
    padding:0
    closePolicy:pending ? Popup.NoAutoClose : Popup.CloseOnEscape
    background:Rectangle {radius:12;color:page.theme.surface;border.color:page.theme.borderStrong}
    function requestLogin(forStudio) {
        if (visible || access.user) return
        studioRequested=forStudio
        name.text=access.recentUsers[0] || ""
        open()
    }
    function reset() {
        password.clear()
        again.clear()
        name.clear()
        feedback.text=""
    }
    function submit() {
        if (access.busy || !visible) return
        if (setup && password.text!==again.text) { feedback.text="两次输入的密码不一致";return }
        feedback.text=""
        pending=true
        if (setup) access.setup(name.text,password.text)
        else access.login(name.text,password.text)
    }
    Connections {
        target: page.access
        function onResult(error) {
            if (!page.pending) return
            page.pending=false
            if (error) {feedback.text=error;password.selectAll();password.forceActiveFocus();return}
            const forStudio=page.studioRequested
            page.close()
            page.authenticated(forStudio)
        }
    }
    property bool pending:false
    onOpened: {
        name.forceActiveFocus()
        name.selectAll()
    }
    onClosed: { reset();studioRequested=false }
    component Label: Text {
        color:page.theme.ink;font.family:page.theme.font;font.pixelSize:13
        textFormat:Text.PlainText
    }
    contentItem:Flickable {
        id:scroll
        clip:true;contentHeight:card.height
        boundsBehavior:Flickable.StopAtBounds
        ScrollBar.vertical:ScrollBar {}
        FocusReveal {viewport:scroll}
        Item {
            id:card
            width:scroll.width
            height:form.implicitHeight+56
            ColumnLayout {
                id:form
                anchors {left:parent.left;right:parent.right;top:parent.top;margins:28}
                spacing:10
                RowLayout {
                    spacing:10
                    Image {source:"../../../remote/workbench.svg";sourceSize:Qt.size(36,36);Layout.preferredWidth:32;Layout.preferredHeight:32}
                    Label {text:page.setup?"创建首个管理员":"账号登录";font.pixelSize:20;font.bold:true}
                }
                Label {Layout.fillWidth:true;wrapMode:Text.Wrap;color:page.theme.muted;Layout.bottomMargin:8
                    text:page.setup?"本机还没有账号。请由管理员完成设置，或取消并继续查看。"
                         :page.studioRequested?"进入编程工作区需要工程师或管理员账号。":"当前为只读模式。登录后可使用账号对应的权限。"}
                Label {text:"账号"}
                LoginNameInput {
                    id:name;objectName:"loginName";theme:page.theme;Layout.fillWidth:true
                    history:page.setup ? [] : page.access.recentUsers
                    placeholderText:page.setup?"设置管理员账号":hasHistory?"选择或输入账号":"输入账号"
                    enabled:!page.access.busy
                    onTextChanged: {
                        if (!page.visible || page.setup) return
                        password.clear()
                        feedback.text=""
                    }
                    onChosen:password.forceActiveFocus()
                    onAccepted:password.forceActiveFocus()
                }
                Label {text:"密码";Layout.topMargin:4}
                AccountInput {
                    id:password;objectName:"loginPassword";theme:page.theme;secret:true;Layout.fillWidth:true
                    placeholderText:page.setup?"至少 8 个字符":"输入密码";enabled:!page.access.busy
                    onAccepted:page.setup?again.forceActiveFocus():page.submit()
                }
                AccountInput {
                    id:again;objectName:"loginConfirm";theme:page.theme;secret:true;Layout.fillWidth:true
                    visible:page.setup;placeholderText:"再次输入密码";enabled:!page.access.busy
                    onAccepted:page.submit()
                }
                Label {id:feedback;visible:!!text;Layout.fillWidth:true;color:page.theme.red;wrapMode:Text.Wrap}
                Label {text:page.access.problem;visible:!!text;Layout.fillWidth:true;color:page.theme.red;wrapMode:Text.Wrap}
                RowLayout {
                    Layout.fillWidth:true;Layout.topMargin:10;spacing:10
                    ShellButton {
                        objectName:"cancelLogin";theme:page.theme;text:"取消"
                        Layout.preferredWidth:90;Layout.preferredHeight:38
                        enabled:!page.pending;onClicked:page.close()
                    }
                    ShellButton {
                        objectName:"submitLogin";theme:page.theme;primary:true;Layout.fillWidth:true
                        Layout.preferredHeight:38;enabled:!page.access.busy&&!page.access.problem
                        text:page.access.busy?"正在验证…":page.setup?"创建并登录":"登录"
                        onClicked:page.submit()
                    }
                }
            }
        }
    }
}
