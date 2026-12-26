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
    signal passwordRequested()
    property var networks: []
    property string selectedIp: ""
    property var activeUrls: []
    readonly property var options: access?.settings || ({})
    readonly property bool secure: !!options.https
    readonly property bool needsPassword: !options.hasPassword
    readonly property bool remoteEnabled: !!options.enabled && !!options.remoteConfigured
    readonly property var network: networks.find(n=>n.ip===selectedIp) || networks[0]
    readonly property string browserUrl: activeUrls.find(url=>/^http:\/\/(127\.|\[::1\])/.test(url)) || ""
    readonly property string phoneUrl: secure ? activeUrls.find(url=>url.startsWith("https://")) || "" : network && port.acceptableInput
        ? "http://"+network.ip+":"+Number(port.text)+(options.prefix||"")+"/" : ""
    readonly property bool phoneListening: !secure && !needsPassword && !!phoneUrl && activeUrls.includes(phoneUrl)
    readonly property bool matchesDraft: !!network && [network.ip,"0.0.0.0"].includes(address.text.trim())
    readonly property string phoneState: secure ? "HTTPS 代理" : !network ? "未找到网卡"
        : !phoneUrl ? "请检查端口" : phoneListening ? "已监听" : !options.enabled ? "未启用"
        : needsPassword ? "仅本机开放" : "尚未监听此地址"
    readonly property string phoneHint: {
        if (secure) return phoneUrl ? "远程访问请通过已配置的 HTTPS 入口登录。" : "已启用强制 HTTPS，请检查监听状态和「反向代理」中的外部 HTTPS 入口。"
        if (!network) return "未检测到局域网 IPv4 地址。请连接 Wi-Fi 或网线后刷新网卡。"
        if (!phoneUrl) return "请填写 1 至 65535 之间的监听端口。"
        if (phoneListening) return "在同一局域网的手机或电脑上，用浏览器打开上方网址，输入访问口令登录。"
        if (needsPassword) return "请先在「访问口令」中设置口令并保存，再回到这里填入监听 IP。本机仍可免登录。"
        return (matchesDraft ? "" : "点击「填入监听 IP」，") + (serve.checked ? "" : "勾选「启用监听」，")
            + "保存设置后，再用其他设备访问。"
    }
    clip: true
    contentWidth: availableWidth

    function refreshNetworks() {
        if (!visible || section!==0 || !access) return
        activeUrls = Array.from(access.addresses)
        // A wired PLC network can be active at the same time as the Wi-Fi router.
        const rank = n => (n.gateway ? 4 : 0) + (n.wifi ? 2 : 0) + (n.ip===options.bind ? 1 : 0)
        networks = secure ? [] : Array.from(access.lanInterfaces()).sort((a,b)=>rank(b)-rank(a))
        if (!networks.some(n=>n.ip===selectedIp)) selectedIp=""
    }
    Connections {
        target: root.access
        function onChanged() { root.refreshNetworks() }
    }

    function load() {
        if (!access || !address) return
        const v = access.settings
        revision = access.revision
        serve.checked=v.enabled; address.text=v.bind; port.text=String(v.port)
        secret.text=""; again.text=""; erase.checked=false
        useProxy.checked=v.proxyEnabled; trusted.text=v.proxy; prefix.text=v.prefix; tls.checked=v.https; external.text=v.publicOrigin||""
        tunnel.checked=v.tunnel; host.text=v.server; tunnelPort.text=String(v.serverPort); mapped.text=String(v.remotePort)
        token.text=""; eraseToken.checked=false
        message=""
        refreshNetworks()
    }
    function save() {
        let values={revision:revision}, password=""
        if(section===0)Object.assign(values,{enabled:serve.checked,bind:address.text.trim(),port:Number(port.text)})
        if(section===1){
            if(needsPassword && !secret.text && !again.text){message="请输入新的远程口令";return}
            if(!erase.checked && secret.text!==again.text){message="两次输入的访问口令必须相同";return}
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
            Caption{text:"监听 IP"} Input{id:address;objectName:"listenIp";Accessible.name:"监听 IP";placeholderText:"127.0.0.1 本机 / 0.0.0.0 所有 IPv4 网卡"}
            Caption{text:"端口"} Input{id:port;objectName:"listenPort";Accessible.name:"监听端口";validator:IntValidator{bottom:1;top:65535}}
            Caption{text:"服务状态"} Info{text:root.access?.status||"服务不可用"}
            Caption{text:showAll.selected && showAll.visible ? "全部地址" : "本机免登录地址"} TextEdit {
                id:links;objectName:"currentBrowserUrl";Layout.fillWidth:true;Layout.minimumWidth:0
                color:root.theme.ink;wrapMode:TextEdit.Wrap;selectByMouse:true;readOnly:true;textFormat:TextEdit.PlainText
                text: showAll.selected && showAll.visible ? root.activeUrls.join("\n") : root.browserUrl || "启动后显示本机地址"
            }
            RowLayout{visible:!!root.browserUrl;Layout.columnSpan:2
                ShellButton{theme:root.theme;text:"复制访问地址";onClicked:{links.selectAll();links.copy();links.deselect();root.message="访问地址已复制"}}
                ShellButton{theme:root.theme;text:"打开浏览器";onClicked:Qt.openUrlExternally(root.browserUrl)}
                ShellButton{id:showAll;visible:root.activeUrls.length>1;theme:root.theme;text:selected?"收起地址":"全部地址";onClicked:selected=!selected}
            }
            BenchPanel {
                objectName:"phoneAccessCard"
                Layout.columnSpan:2; Layout.fillWidth:true; Layout.topMargin:10
                theme:root.theme; color:theme.surface
                implicitHeight:phoneLayout.implicitHeight+26
                ColumnLayout {
                    id:phoneLayout
                    anchors {left:parent.left;right:parent.right;top:parent.top;margins:13}
                    spacing:9
                    RowLayout {
                        Layout.fillWidth:true;spacing:10
                        BenchText {objectName:"remoteAddressTitle";theme:root.theme;text:"远程候选地址";font.bold:true;font.pixelSize:14}
                        BenchText {
                            objectName:"phoneStatus";theme:root.theme;text:root.phoneState
                            color:root.phoneListening ? theme.okInk : root.secure ? theme.accentInk : theme.amber
                            font.pixelSize:12
                        }
                        Item {Layout.fillWidth:true}
                        ShellButton {
                            objectName:"refreshAdapters";theme:root.theme;text:"刷新网卡";visible:!root.secure
                            onClicked:{root.refreshNetworks();root.message=""}
                        }
                    }
                    RowLayout {
                        visible:!!root.phoneUrl; Layout.fillWidth:true;spacing:8
                        TextEdit {
                            id:phoneLink;objectName:"phoneUrl";Accessible.name:"远程候选地址"
                            Layout.fillWidth:true;Layout.minimumWidth:0;readOnly:true;selectByMouse:true
                            text:root.phoneUrl;textFormat:TextEdit.PlainText;wrapMode:TextEdit.Wrap
                            color:root.theme.accentInk;font.family:root.theme.mono;font.pixelSize:18;font.bold:true
                        }
                        ShellButton {
                            theme:root.theme;text:"复制远程地址"
                            onClicked:{phoneLink.selectAll();phoneLink.copy();phoneLink.deselect();root.message="远程地址已复制"}
                        }
                    }
                    RowLayout {
                        visible:!root.secure && !!root.network; Layout.fillWidth:true;spacing:8
                        WorkbenchComboBox {
                            objectName:"phoneNetwork";theme:root.theme;Accessible.name:"远程访问网卡"
                            Layout.fillWidth:true;Layout.maximumWidth:380;Layout.minimumWidth:0
                            model:root.networks.map((n,i)=>n.name+"  ·  "+n.ip+(i===0 && (n.gateway || n.wifi)?"  ·  推荐":""))
                            currentIndex:root.networks.findIndex(n=>n.ip===root.network?.ip)
                            onActivated:index=>root.selectedIp=root.networks[index].ip
                        }
                        ShellButton {
                            objectName:"phoneAction";theme:root.theme
                            text:root.needsPassword?"设置访问口令":"填入监听 IP"
                            visible:root.needsPassword || !root.matchesDraft
                            onClicked:{
                                if(root.needsPassword){root.passwordRequested();return}
                                address.text=root.network.ip
                                root.message="已填入监听 IP，尚未保存"
                            }
                        }
                    }
                    Info {objectName:"phoneHint";text:root.phoneHint;secondary:true;elide:Text.ElideNone}
                }
            }
        }
        GridLayout {
            visible:root.section===1; columns:2; Layout.fillWidth:true; Layout.margins:14
            Caption{text:"本机访问"} Info{objectName:"localAccessStatus";text:"免登录";color:root.theme.okInk;font.bold:true}
            Caption{text:"远程访问"} Info{objectName:"remoteAccessStatus";text:root.needsPassword?"未设置口令，远程访问不可用":"必须验证口令 · 已设置";color:root.needsPassword?root.theme.amber:root.theme.okInk}
            Info{Layout.columnSpan:2;secondary:true;text:"通过「浏览器访问」中的本机地址直接打开。局域网、反向代理和内网穿透均需口令。"}
            Caption{text:"新远程口令"} Input{id:secret;objectName:"newRemotePassword";Accessible.name:"新远程口令";enabled:!erase.checked;echoMode:TextInput.Password;placeholderText:root.needsPassword?"至少 4 个字符":"留空沿用现有口令"}
            Caption{text:"再次输入"} Input{id:again;objectName:"confirmRemotePassword";Accessible.name:"再次输入口令";enabled:!erase.checked;echoMode:TextInput.Password}
            Caption{text:"清除口令"} WorkbenchCheckBox{id:erase;objectName:"clearRemotePassword";theme:root.theme;text:"清除已保存的远程口令";enabled:!root.needsPassword && !root.remoteEnabled}
            Info{Layout.columnSpan:2;secondary:true;text:root.remoteEnabled?"修改口令后，远程浏览器需要重新登录。关闭远程入口后才可清除口令。":"保存口令后，可在「浏览器访问」中选择网卡并启用远程监听。"}
        }
        GridLayout {
            visible:root.section===2; columns:2; Layout.fillWidth:true; Layout.margins:14
            Caption{text:"反向代理"} WorkbenchCheckBox{id:useProxy;theme:root.theme;text:"信任指定代理的转发请求"}
            Info{visible:useProxy.checked;Layout.columnSpan:2;secondary:true;text:"请将代理转发到「浏览器访问」中配置的监听端口（"+root.options.port+"）。请勿转发本机免登录地址。"}
            Caption{text:"子路径前缀"} Input{id:prefix;Accessible.name:"子路径前缀";placeholderText:"例如 /workbench，根路径留空"}
            Caption{text:"可信代理 IP"} Input{id:trusted;enabled:useProxy.checked;Accessible.name:"可信代理 IP";placeholderText:"多个地址用逗号分隔"}
            Caption{text:"强制 HTTPS"} WorkbenchCheckBox{id:tls;theme:root.theme;enabled:useProxy.checked;text:"远程访问仅接受由代理终止 TLS 的请求"}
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
            ShellButton{theme:root.theme;objectName:"saveRemoteSettings";text:"保存设置";primary:true;enabled:!!root.access;onClicked:root.save()}
            ShellButton{theme:root.theme;text:"重新载入";enabled:!!root.access;onClicked:root.load()}
            Info{text:root.message}
        }
    }
}
