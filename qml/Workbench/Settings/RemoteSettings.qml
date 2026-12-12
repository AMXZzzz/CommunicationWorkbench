pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import QtQuick.Controls
import QtQuick.Layouts

ScrollView {
    id: root
    required property var theme
    property var access: null
    property int section: 0
    property string revision: ""
    property string message: ""
    clip: true
    contentWidth: availableWidth

    function load() {
        if (!access || !address) return
        const v = access.settings
        revision = access.revision
        serve.checked=v.enabled; address.text=v.bind; port.text=String(v.port)
        localOnly.checked=v.localOnly;secret.text=""; again.text=""; erase.checked=false
        useProxy.checked=v.proxyEnabled; trusted.text=v.proxy; prefix.text=v.prefix; tls.checked=v.https; external.text=v.publicOrigin||""
        tunnel.checked=v.tunnel; host.text=v.server; tunnelPort.text=String(v.serverPort); mapped.text=String(v.remotePort)
        token.text=""; eraseToken.checked=false
        message=""
    }
    function save() {
        let values={revision:revision}, password=""
        if(section===0)Object.assign(values,{enabled:serve.checked,bind:address.text.trim(),port:Number(port.text)})
        if(section===1){
            if(secret.text!==again.text){message="两次输入的访问口令必须相同";return}
            values.localOnly=localOnly.checked
            if(localOnly.checked)Object.assign(values,{bind:access.settings.bind==="::1"?"::1":"127.0.0.1",proxyEnabled:false,https:false,tunnel:false})
            if(erase.checked)values.clearPassword=true;else password=secret.text
        }
        if(section===2)Object.assign(values,{prefix:prefix.text.trim(),proxyEnabled:useProxy.checked,proxy:trusted.text.trim(),
            https:useProxy.checked&&tls.checked,publicOrigin:external.text.trim()})
        if(section===3){
            Object.assign(values,{tunnel:tunnel.checked,server:host.text.trim(),serverPort:Number(tunnelPort.text),remotePort:Number(mapped.text)})
            if(eraseToken.checked || token.text)values.token=eraseToken.checked?"":token.text
        }
        const error=access.apply(values,password)
        if(error){message=error;return}
        load();message="设置已保存"
    }
    onSectionChanged: load()
    onVisibleChanged: if(visible)load()
    Component.onCompleted: load()

    component Input: VarInput { theme:root.theme; Layout.fillWidth:true }
    component Caption: BenchText { theme:root.theme; secondary:true; Layout.preferredWidth:110 }
    component Info: BenchText { theme:root.theme; Layout.fillWidth:true; wrapMode:Text.Wrap }
    ColumnLayout {
        width:root.availableWidth; spacing:12
        GridLayout {
            visible:root.section===0; columns:2; Layout.fillWidth:true; Layout.margins:14
            Caption{text:"浏览器服务"} WorkbenchCheckBox{id:serve;theme:root.theme;text:"启用监听"}
            Caption{text:"监听 IP"} Input{id:address;Accessible.name:"监听 IP";placeholderText:"127.0.0.1 本机 / 0.0.0.0 局域网"}
            Caption{text:"端口"} Input{id:port;Accessible.name:"监听端口";validator:IntValidator{bottom:1;top:65535}}
            Caption{text:"服务状态"} Info{text:root.access?.status||"服务不可用"}
            Caption{text:"访问地址"} TextEdit{id:links;Layout.fillWidth:true;color:root.theme.ink;wrapMode:TextEdit.Wrap;selectByMouse:true;readOnly:true;text:(root.access?.addresses||[]).join("\n")||(root.access?.settings.https?"使用可信代理的 HTTPS 地址":"启动后显示可用地址")}
            RowLayout{visible:!!root.access?.addresses.length;Layout.columnSpan:2
                ShellButton{theme:root.theme;text:"复制访问地址";onClicked:{links.selectAll();links.copy();links.deselect();root.message="访问地址已复制"}}
                ShellButton{theme:root.theme;text:"打开浏览器";onClicked:Qt.openUrlExternally(root.access.addresses[0])}
            }
        }
        GridLayout {
            visible:root.section===1; columns:2; Layout.fillWidth:true; Layout.margins:14
            Caption{text:"当前口令"} Info{text:root.access?.settings.hasPassword?"已设置":"未设置"}
            Caption{text:"本机值班"} WorkbenchCheckBox{id:localOnly;theme:root.theme;objectName:"localOnlyMode";text:"仅本机浏览器免登录"}
            Info{visible:localOnly.checked;Layout.columnSpan:2;text:"保存后将只监听本机回环地址，关闭反向代理和内网穿透。访问设置由桌面管理。"}
            Caption{text:"新访问口令"} Input{id:secret;Accessible.name:"新访问口令";enabled:!erase.checked&&!localOnly.checked;echoMode:TextInput.Password;placeholderText:root.access?.settings.hasPassword?"留空沿用现有口令":"至少 4 个字符"}
            Caption{text:"再次输入"} Input{id:again;Accessible.name:"再次输入口令";enabled:!erase.checked&&!localOnly.checked;echoMode:TextInput.Password}
            Caption{text:"清除口令"} WorkbenchCheckBox{id:erase;theme:root.theme;text:"清除已保存的口令";enabled:!!root.access?.settings.hasPassword && (localOnly.checked||!root.access?.settings.enabled)}
            Info{visible:!localOnly.checked;Layout.columnSpan:2;text:"修改口令后，所有浏览器需要重新登录。"}
        }
        GridLayout {
            visible:root.section===2; columns:2; Layout.fillWidth:true; Layout.margins:14
            Caption{text:"反向代理"} WorkbenchCheckBox{id:useProxy;theme:root.theme;text:"信任指定代理的转发请求"}
            Caption{text:"子路径前缀"} Input{id:prefix;Accessible.name:"子路径前缀";placeholderText:"例如 /workbench，根路径留空"}
            Caption{text:"可信代理 IP"} Input{id:trusted;enabled:useProxy.checked;Accessible.name:"可信代理 IP";placeholderText:"多个地址用逗号分隔"}
            Caption{text:"强制 HTTPS"} WorkbenchCheckBox{id:tls;theme:root.theme;enabled:useProxy.checked;text:"仅接受由代理终止 TLS 的请求"}
            Caption{text:"外部 HTTPS 入口"} Input{id:external;enabled:useProxy.checked&&tls.checked;Accessible.name:"外部 HTTPS 入口";placeholderText:"https://workshop.example.com"}
            Info{visible:useProxy.checked&&tls.checked;Layout.columnSpan:2;text:"强制 HTTPS 后，浏览器将记录 30 天 HSTS。"}
        }
        GridLayout {
            visible:root.section===3; columns:2; Layout.fillWidth:true; Layout.margins:14
            Caption{text:"内网穿透"} WorkbenchCheckBox{id:tunnel;theme:root.theme;text:"通过 frpc 连接 frps"}
            Caption{text:"frps 主机"} Input{id:host;Accessible.name:"frps 主机"}
            Caption{text:"frps 端口"} Input{id:tunnelPort;Accessible.name:"frps 端口";validator:IntValidator{bottom:1;top:65535}}
            Caption{text:"映射端口"} Input{id:mapped;Accessible.name:"映射端口";validator:IntValidator{bottom:1;top:65535}}
            Caption{text:"frps Token"} Input{id:token;Accessible.name:"frps Token";enabled:!eraseToken.checked;echoMode:TextInput.Password;placeholderText:root.access?.settings.hasToken?"已设置，留空保留":"按 frps 配置填写"}
            Caption{visible:!!root.access?.settings.hasToken;text:"清除 Token"} WorkbenchCheckBox{id:eraseToken;theme:root.theme;visible:!!root.access?.settings.hasToken;text:"清除已保存的 Token"}
            Caption{text:"客户端状态"} Info{text:root.access?.tunnelStatus||"未启用"}
        }
        RowLayout {
            Layout.leftMargin:14;Layout.rightMargin:14;Layout.fillWidth:true
            ShellButton{theme:root.theme;text:"保存设置";primary:true;enabled:!!root.access;onClicked:root.save()}
            ShellButton{theme:root.theme;text:"重新载入";enabled:!!root.access;onClicked:root.load()}
            Info{text:root.message}
        }
    }
}
