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
    property bool recovering:false
    readonly property bool setup: !access.configured
    readonly property real desiredHeight:(issued.active?issued.implicitHeight:form.implicitHeight)+56
    width: Math.min(parent.width-36,416)
    height: Math.min(parent.height-36,desiredHeight)
    anchors.centerIn:parent
    modal:true
    focus:true
    padding:0
    closePolicy:pending || issued.active ? Popup.NoAutoClose : Popup.CloseOnEscape
    background:Rectangle {radius:12;color:page.theme.surface;border.color:page.theme.borderStrong}
    function requestLogin(forStudio) {
        if (visible || access.user) return
        studioRequested=forStudio
        name.text=access.recentUsers[0] || ""
        open()
    }
    function clearInputs() {
        recovery.clear()
        password.clear()
        again.clear()
        feedback.text=""
        success.text=""
    }
    function switchMode(resetPassword) {
        if (pending) return
        clearInputs()
        recovering=resetPassword
        scroll.contentY=0
        if(!name.text.trim())name.forceActiveFocus()
        else if (recovering)recovery.forceActiveFocus()
        else password.forceActiveFocus()
    }
    function finishLogin() {
        const forStudio=studioRequested
        close()
        authenticated(forStudio)
    }
    function submit() {
        if (access.busy || !visible || issued.active || pending) return
        success.text=""
        if (!name.text.trim()) { feedback.text="请输入账号";name.forceActiveFocus();return }
        if (recovering && !recovery.text.trim()) { feedback.text="请输入一次性恢复码";recovery.forceActiveFocus();return }
        if (!password.text) { feedback.text=recovering?"请输入新密码":"请输入密码";password.forceActiveFocus();return }
        if ((setup || recovering) && password.text!==again.text) { feedback.text="两次输入的密码不一致";again.forceActiveFocus();return }
        feedback.text=""
        pending=true
        if (setup) access.setup(name.text,password.text)
        else if (recovering) access.recoverPassword(name.text,recovery.text,password.text)
        else access.login(name.text,password.text)
    }
    Connections {
        target: page.access
        function onRecoveryCodeIssued(code) {
            if(!page.pending || !page.visible)return
            page.clearInputs()
            issued.present(code)
            scroll.contentY=0
        }
        function onResult(error) {
            if (!page.pending) return
            page.pending=false
            if (error) {
                feedback.text=error
                const field=page.recovering && error.includes("恢复码")?recovery:password
                field.selectAll();field.forceActiveFocus();return
            }
            if(!issued.active && !page.recovering)page.finishLogin()
        }
    }
    property bool pending:false
    onOpened: {
        name.forceActiveFocus()
        name.selectAll()
    }
    onClosed: {
        issued.clear()
        recovering=false;pending=false;studioRequested=false
        clearInputs();name.clear();scroll.contentY=0
    }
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
            height:page.desiredHeight
            RecoveryCodeCard {
                id:issued;objectName:"loginRecoveryCard";theme:page.theme
                anchors {left:parent.left;right:parent.right;top:parent.top;margins:28}
                account:name.text.trim()
                title:page.recovering?"密码已重置，旧恢复码已失效":"管理员已创建"
                doneText:page.recovering?"返回登录":"完成"
                onDone:{
                    issued.clear()
                    if(!page.recovering){page.finishLogin();return}
                    page.switchMode(false)
                    success.text="密码已重置，请用新密码登录。"
                }
            }
            ColumnLayout {
                id:form
                visible:!issued.active
                anchors {left:parent.left;right:parent.right;top:parent.top;margins:28}
                spacing:10
                RowLayout {
                    spacing:10
                    Image {source:"../../../remote/workbench.svg";sourceSize:Qt.size(36,36);Layout.preferredWidth:32;Layout.preferredHeight:32}
                    Label {text:page.setup?"创建首个管理员":page.recovering?"重置密码":"账号登录";font.pixelSize:20;font.bold:true}
                }
                Label {Layout.fillWidth:true;wrapMode:Text.Wrap;color:page.theme.muted;Layout.bottomMargin:8
                    text:page.setup?"请由管理员完成设置。创建成功后，请保存一次性恢复码。"
                         :page.recovering?"请使用已保存的恢复码。重置成功后会换发新码。"
                         :page.studioRequested?"管理扩展工程需要工程师或管理员账号。":"当前为只读模式。登录后可使用账号对应的权限。"}
                Label {id:success;objectName:"loginSuccess";visible:!!text;Layout.fillWidth:true;color:page.theme.okInk;wrapMode:Text.Wrap}
                Label {text:"账号"}
                LoginNameInput {
                    id:name;objectName:"loginName";theme:page.theme;Layout.fillWidth:true
                    history:page.setup ? [] : page.access.recentUsers
                    placeholderText:page.setup?"设置管理员账号":hasHistory?"选择或输入账号":"输入账号"
                    enabled:!page.access.busy
                    onTextChanged: {
                        if (!page.visible || page.setup) return
                        page.clearInputs()
                    }
                    onChosen:page.recovering?recovery.forceActiveFocus():password.forceActiveFocus()
                    onAccepted:page.recovering?recovery.forceActiveFocus():password.forceActiveFocus()
                }
                Label {visible:page.recovering;text:"一次性恢复码"}
                AccountInput {
                    id:recovery;objectName:"loginRecoveryCode";theme:page.theme;secret:true
                    Layout.fillWidth:true;visible:page.recovering;enabled:!page.access.busy
                    placeholderText:"输入或粘贴恢复码";Accessible.name:"一次性恢复码"
                    onAccepted:password.forceActiveFocus()
                }
                RowLayout {
                    Layout.fillWidth:true
                    Label {text:page.recovering?"新密码":"密码";Layout.fillWidth:true}
                    AbstractButton {
                        id:forgot;objectName:"forgotPassword";text:"忘记密码？"
                        visible:!page.setup && !page.recovering && !page.access.problem
                        enabled:!page.access.busy
                        hoverEnabled:true
                        implicitHeight:26;implicitWidth:link.implicitWidth+4
                        Accessible.name:text
                        contentItem:Label {
                            id:link;text:forgot.text;color:page.theme.accentInk
                            font.underline:forgot.hovered || forgot.visualFocus
                            verticalAlignment:Text.AlignVCenter
                        }
                        onClicked:page.switchMode(true)
                    }
                }
                AccountInput {
                    id:password;objectName:"loginPassword";theme:page.theme;secret:true;Layout.fillWidth:true
                    Accessible.name:page.recovering?"新密码":"密码"
                    placeholderText:page.setup||page.recovering?"至少 8 个字符":"输入密码";enabled:!page.access.busy
                    onAccepted:page.setup||page.recovering?again.forceActiveFocus():page.submit()
                }
                AccountInput {
                    id:again;objectName:"loginConfirm";theme:page.theme;secret:true;Layout.fillWidth:true
                    Accessible.name:placeholderText
                    visible:page.setup||page.recovering;placeholderText:page.recovering?"再次输入新密码":"再次输入密码";enabled:!page.access.busy
                    onAccepted:page.submit()
                }
                Label {visible:page.recovering;Layout.fillWidth:true;color:page.theme.muted;wrapMode:Text.Wrap
                    text:"没有恢复码？请另一位管理员登录后，点击头像，在「账号管理」中编辑你的账号并重置密码。"}
                Label {
                    id:feedback;objectName:"loginError"
                    Layout.fillWidth:true;Layout.minimumHeight:18
                    color:page.theme.red;wrapMode:Text.Wrap
                }
                Label {text:page.access.problem;visible:!!text;Layout.fillWidth:true;color:page.theme.red;wrapMode:Text.Wrap}
                RowLayout {
                    Layout.fillWidth:true;spacing:10
                    ShellButton {
                        objectName:"cancelLogin";theme:page.theme;text:page.recovering?"返回登录":"取消"
                        Layout.preferredWidth:90;Layout.preferredHeight:38
                        enabled:!page.pending;onClicked:page.recovering?page.switchMode(false):page.close()
                    }
                    ShellButton {
                        objectName:"submitLogin";theme:page.theme;primary:true;Layout.fillWidth:true
                        Layout.preferredHeight:38;enabled:!page.access.busy&&!page.access.problem
                        text:page.access.busy?"正在验证…":page.setup?"创建并登录":page.recovering?"重置密码":"登录"
                        onClicked:page.submit()
                    }
                }
            }
        }
    }
}
