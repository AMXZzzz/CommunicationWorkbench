pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import Workbench.Primitives

Popup {
    id:panel
    required property var theme
    required property var access
    signal signOut()
    signal openTasks()
    signal openStudio()
    readonly property var roles:access.roleNames
    readonly property var descriptions:[
        "查看实时数据、报警、通讯日志和运行中心",
        "另可连接设备、读写变量、操作产线及启停已授权任务",
        "另可修改工程配置、系统设置与开发扩展",
        "拥有工程师权限，并可创建账号、分配角色及重置密码"
    ]
    property string mode:"home"
    property bool pending:false
    readonly property bool editing:mode==="edit" || mode==="new"
    width:Math.min(parent.width-32,550)
    height:Math.min(parent.height-28,body.implicitHeight+46)
    anchors.centerIn:parent;modal:true;focus:true;padding:22
    closePolicy:access.busy || issued.active ? Popup.NoAutoClose:Popup.CloseOnEscape
    background:Rectangle {color:panel.theme.surface;border.color:panel.theme.borderStrong;radius:10}
    function showMode(next,record) {
        issued.clear()
        mode=next
        if(next!=="avatar")avatarEditor.clear()
        avatarError.text=""
        error.text=""
        name.text=record?.name||""
        rank.currentIndex=record?roles.indexOf(record.role):0
        available.checked=record?.enabled??true
        old.clear();password.clear();again.clear()
        scroll.contentY=0
        if(next==="new")name.forceActiveFocus()
        if(next==="password" || next==="recovery")old.forceActiveFocus()
    }
    onAboutToShow:showMode("home")
    onClosed:{pending=false;issued.clear();old.clear();password.clear();again.clear();avatarEditor.clear()}
    function previewAvatar(file) {
        showMode("avatar")
        avatarEditor.load(file)
    }
    Dialogs.FileDialog {
        id: picker
        title: "选择头像"
        fileMode: Dialogs.FileDialog.OpenFile
        nameFilters: ["图片 (*.png *.jpg *.jpeg *.webp *.bmp)"]
        onAccepted: panel.previewAvatar(selectedFile)
    }
    function submit(){
        if(access.busy || pending || issued.active)return
        if(mode!=="remove" && password.text!==again.text){error.text="两次输入的密码不一致";return}
        pending=true
        if(mode==="password")access.changePassword(old.text,password.text)
        else if(mode==="recovery")access.generateRecoveryCode(old.text)
        else if(mode==="remove")access.removeAccount(name.text)
        else access.saveAccount(name.text,rank.currentText,password.text,available.checked,mode==="new")
    }
    Connections {
        target:panel.access
        function onRecoveryCodeIssued(code){
            if(!panel.pending || !panel.visible)return
            old.clear();password.clear();again.clear();error.text=""
            issued.present(code)
            scroll.contentY=0
        }
        function onResult(message){
            if(!panel.pending)return
            panel.pending=false
            if(message){error.text=message;if(panel.mode==="recovery"){old.selectAll();old.forceActiveFocus()}return}
            if(!issued.active)panel.showMode("home")
        }
    }
    component Label:Text {
        color:panel.theme.ink;font.family:panel.theme.font;font.pixelSize:13
        textFormat:Text.PlainText;elide:Text.ElideRight
    }
    component Btn:ShellButton {theme:panel.theme;enabled:!panel.access.busy}
    component Field:AccountInput {theme:panel.theme;Layout.fillWidth:true;enabled:!panel.access.busy}
    contentItem:Flickable {
        id:scroll
        contentHeight:body.implicitHeight;clip:true;boundsBehavior:Flickable.StopAtBounds
        ScrollBar.vertical:ScrollBar {}
        FocusReveal {viewport:scroll}
        ColumnLayout {
            id:body;width:scroll.width-10;spacing:12
            RecoveryCodeCard {
                id:issued;objectName:"accountRecoveryCard"
                theme:panel.theme;Layout.fillWidth:true;account:panel.access.user
                title:panel.mode==="password"?"密码已修改，恢复码已更新":"请保存新的恢复码"
                onDone:panel.showMode("home")
            }
            RowLayout {
                visible:!issued.active
                AbstractButton {
                    visible:panel.mode==="home"
                    enabled:!panel.access.busy
                    Layout.preferredWidth:44;Layout.preferredHeight:44;Layout.rightMargin:5
                    padding:0;hoverEnabled:true
                    Accessible.name:"选择头像"
                    onClicked:picker.open()
                    contentItem:AccountAvatar {account:panel.access.user;photo:panel.access.avatar;theme:panel.theme}
                    background:Rectangle {anchors.fill:parent;anchors.margins:-2;radius:width/2;color:"transparent"
                        border.color:parent.hovered||parent.visualFocus?panel.theme.navAccent:"transparent"}
                }
                Label {font.pixelSize:17;font.bold:true;Layout.fillWidth:true
                    text:({home:panel.access.user,avatar:"调整头像",password:"修改密码",recovery:"密码恢复码",edit:"编辑账号",new:"新建账号",remove:"删除账号"})[panel.mode]}
                Label {text:panel.access.role;color:panel.theme.accentInk;visible:panel.mode==="home"}
                Btn {objectName:"changeAvatar";visible:panel.mode==="home";text:"更换头像";onClicked:picker.open()}
                Btn {objectName:"resetAvatar";visible:panel.mode==="home" && !!panel.access.avatar;text:"恢复默认";onClicked:avatarError.text=panel.access.resetAvatar()}
                Btn {text:"关闭";onClicked:panel.close()}
            }
            Label {id:avatarError;visible:!!text;color:panel.theme.red;Layout.fillWidth:true}
            AvatarEditor {
                id:avatarEditor;theme:panel.theme;access:panel.access
                visible:panel.mode==="avatar";Layout.fillWidth:true
                onReselect:picker.open()
                onDone:panel.showMode("home")
            }
            ColumnLayout {
                Layout.fillWidth:true;visible:panel.mode==="home";spacing:12
                Label {Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone;color:panel.theme.muted
                    text:panel.descriptions[panel.roles.indexOf(panel.access.role)]||""}
                RowLayout {
                    Btn {text:"修改密码";onClicked:panel.showMode("password")}
                    Btn {text:"运行中心";onClicked:{panel.close();panel.openTasks()}}
                    Btn {
                        objectName:"openStudioButton"
                        visible:panel.access.canConfigure
                        glyph:"terminal";text:"扩展开发"
                        Accessible.description:"打开 扩展工程与 VS Code，Ctrl+Alt+D"
                        ToolTip.visible:hovered || visualFocus
                        ToolTip.delay:400
                        ToolTip.text:"扩展工程与 VS Code  ·  Ctrl+Alt+D"
                        onClicked:{panel.close();panel.openStudio()}
                    }
                    Item {Layout.fillWidth:true}
                    Btn {text:"退出登录";objectName:"accountLogout";danger:true;onClicked:{panel.close();panel.signOut()}}
                }
                Label {text:"退出后返回默认用户（只读），设备通讯和后台任务继续运行。";color:panel.theme.muted;font.pixelSize:12}
                Rectangle {Layout.fillWidth:true;implicitHeight:1;color:panel.theme.line}
                RowLayout {
                    Layout.fillWidth:true
                    ColumnLayout {
                        Layout.fillWidth:true;spacing:4
                        Label {text:"密码恢复码";font.bold:true}
                        Label {Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone;color:panel.theme.muted
                            text:panel.access.hasRecoveryCode?"已设置。遗失时可换发新码。":"尚未设置。忘记密码时可用恢复码重置。"}
                    }
                    Btn {objectName:"manageRecoveryCode";text:panel.access.hasRecoveryCode?"更换恢复码":"生成恢复码"
                        onClicked:panel.showMode("recovery")}
                }
                Rectangle {visible:panel.access.administrator;Layout.fillWidth:true;implicitHeight:1;color:panel.theme.line}
                RowLayout {
                    visible:panel.access.administrator
                    Label {text:"账号管理";font.bold:true;Layout.fillWidth:true}
                    Btn {text:"＋ 新建账号";objectName:"accountAdd";primary:true;onClicked:panel.showMode("new")}
                }
                Repeater {
                    model:panel.access.accounts
                    delegate:RowLayout {
                        id:row
                        required property var modelData
                        readonly property bool self:modelData.name===panel.access.user
                        Layout.fillWidth:true
                        Label {text:row.modelData.name;Layout.fillWidth:true}
                        Label {text:row.modelData.role;Layout.preferredWidth:60}
                        Label {text:row.self?"当前":row.modelData.enabled?"正常":"已停用";Layout.preferredWidth:60;color:row.modelData.enabled?panel.theme.okInk:panel.theme.red}
                        Btn {text:"编辑";enabled:!row.self;onClicked:panel.showMode("edit",row.modelData)}
                        Btn {text:"删除";danger:true;enabled:!row.self;onClicked:panel.showMode("remove",row.modelData)}
                    }
                }
            }
            ColumnLayout {
                visible:panel.mode!=="home" && panel.mode!=="avatar" && !issued.active;spacing:10;Layout.fillWidth:true
                Label {visible:panel.mode==="remove";text:"确定删除账号「"+name.text+"」？";Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone}
                Field {id:name;visible:panel.editing;objectName:"accountName";placeholderText:"账号";readOnly:panel.mode!=="new"}
                RowLayout {
                    visible:panel.editing
                    Label {text:"角色"}
                    WorkbenchComboBox {id:rank;objectName:"accountRole";theme:panel.theme;model:panel.roles;Layout.fillWidth:true}
                    WorkbenchCheckBox {id:available;theme:panel.theme;text:"启用账号"}
                }
                Label {visible:panel.editing;text:panel.descriptions[rank.currentIndex]||"";color:panel.theme.muted;Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone}
                Label {visible:panel.mode==="edit";Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone;color:panel.theme.muted
                    text:"重置密码、停用或更改角色会使该账号原有的恢复码失效。"}
                Label {visible:panel.mode==="recovery" || (panel.mode==="password" && panel.access.hasRecoveryCode)
                    Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone;color:panel.theme.muted
                    text:panel.mode==="password"?"修改密码后将换发恢复码，请保存新码。"
                        :panel.access.hasRecoveryCode?"请输入当前密码。生成新恢复码后，旧码立即失效。"
                        :"请输入当前密码，为自己的账号生成一次性恢复码。"}
                Field {id:old;objectName:"accountCurrentPassword";secret:true;visible:panel.mode==="password" || panel.mode==="recovery"
                    placeholderText:"当前密码";onAccepted:panel.mode==="recovery"?panel.submit():password.forceActiveFocus()}
                Field {id:password;objectName:"accountPassword";secret:true;visible:panel.mode!=="remove" && panel.mode!=="recovery"
                    placeholderText:panel.mode==="edit"?"重置密码，留空保持不变":"新密码，至少 8 个字符";onAccepted:again.forceActiveFocus()}
                Field {id:again;objectName:"accountConfirm";secret:true;visible:password.visible;placeholderText:"再次输入新密码";onAccepted:panel.submit()}
                Label {id:error;visible:!!text;color:panel.theme.red;Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone}
                RowLayout {
                    Item {Layout.fillWidth:true}
                    Btn {text:"取消";onClicked:panel.showMode("home")}
                    Btn {objectName:"accountSave";text:panel.access.busy?"正在验证…":panel.mode==="remove"?"确认删除":panel.mode==="recovery"?"生成新恢复码":"保存";danger:panel.mode==="remove";primary:!danger;onClicked:panel.submit()}
                }
            }
        }
    }
}
