pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Templates
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts

WorkbenchPopup {
    id:term
    property bool pending:false
    property bool sending:false
    property string route:""
    property string scopeDescription:""
    property double receivedBytes:0
    signal clearRequested()
    property string lastText:""
    property string lastHex:""
    property bool hasLiveFrame:false
    signal startRequested()
    signal stopRequested()
    signal sendRequested(string payload,bool hex)
    function presentFrame(text,hex) {
        hasLiveFrame=true;lastText=text;lastHex=hex
        lastFrame=rxMode.currentIndex===1 ? hex : text
    }
    property bool linkOnline:false
    property string deviceName:""
    property string variableName:""
    property string lastFrame:""
    property string feedback:""
    property bool invalid:false
    property bool running:false
    readonly property bool narrow: width < 670
    readonly property bool shortWindow: height < 350
    property bool showTransmit: false
    property var savedOptions: ({})
    signal optionsEdited(var changes)
    parent:Overlay.overlay;anchors.centerIn:parent;width:Math.min(790,parent?parent.width-30:790);height:Math.min(434,parent?parent.height-26:434)
    modal:true;focus:true;padding:0;closePolicy:Popup.CloseOnEscape
    onAboutToHide:{saveOptions();if(running||pending)stopRequested();running=false;pending=false;sending=false}
    background:Rectangle{color:term.theme.surface;border.color:term.theme.line;radius:9}
    scrimColor: "#88090E17"
    function showFor(device,variable,rs,re,ts,te,prev,options){
        showTransmit=false
        deviceName=device;variableName=variable;rxStart.text=rs||"";rxEnd.text=re||"";txStart.text=ts||"";txEnd.text=te||""
        var opt=options||{}
        rxMode.currentIndex=opt.rxHex?1:0;txMode.currentIndex=opt.txHex?1:0;splitBox.checked=opt.split!==false;payloadBox.text=opt.payload||""
        savedOptions=draftOptions()
        lastFrame=prev||"";lastText="";lastHex="";hasLiveFrame=false;pending=false;sending=false;receivedBytes=0;feedback="";invalid=false;running=false;open()
    }
    function toBytes(text){
        var encoded=encodeURIComponent(text),arr=[]
        for(var i=0;i<encoded.length;++i){if(encoded[i]==="%"){arr.push(parseInt(encoded.slice(i+1,i+3),16));i+=2}else arr.push(encoded.charCodeAt(i))}
        return arr
    }
    function parseHex(s){
        var clean=s.replace(/\s/g,"")
        if(!/^(?:[0-9A-Fa-f]{2})*$/.test(clean))throw Error("HEX 应为完整字节")
        return (clean.match(/../g)||[]).map(b=>parseInt(b,16))
    }
    function marker(s){return /^text:/i.test(s)?toBytes(s.slice(5)):parseHex(s)}
    function draftOptions(){
        return {rxStart:rxStart.text,rxEnd:rxEnd.text,txStart:txStart.text,txEnd:txEnd.text,
            rxHex:rxMode.currentIndex===1,txHex:txMode.currentIndex===1,split:splitBox.checked,payload:payloadBox.text}
    }
    function saveOptions(){
        try{[rxStart.text,rxEnd.text,txStart.text,txEnd.text].forEach(marker)}
        catch(e){invalid=true;feedback="分隔符使用完整 HEX 字节，或 text:文本";return false}
        const draft=draftOptions(), changes={}
        for(const field of Object.keys(draft))if(draft[field]!==savedOptions[field])changes[field]=draft[field]
        savedOptions=draft;invalid=false
        if(Object.keys(changes).length)optionsEdited(changes)
        return true
    }
    function sendFrame(){
        if(!running||!saveOptions())return
        try{
            var body=txMode.currentIndex===1?parseHex(payloadBox.text):toBytes(payloadBox.text)
            var packet=marker(txStart.text).concat(body,marker(txEnd.text))
            if(!packet.length){invalid=true;feedback="请输入待发送数据";return}
            sending=true;sendRequested(payloadBox.text,txMode.currentIndex===1)
        }catch(err){invalid=true;feedback="发送格式为 HEX，请输入完整字节"}
    }
    component Caption:Text{textFormat:Text.PlainText;font.family:term.theme.font;font.pixelSize:12;color:term.theme.muted;elide:Text.ElideRight}
    component FormatPicker:WorkbenchComboBox{ theme:term.theme;
        model:["UTF-8 文本","HEX"];Layout.preferredWidth:104;Layout.preferredHeight:28;font.family:term.theme.font;font.pixelSize:11
    }
    component Marker:WorkbenchComboBox { theme:term.theme;
        id:mark;property alias text:mark.editText
        editable:true;model:["","02","03","0D","0A","0D 0A"];Layout.fillWidth:true;Layout.preferredWidth:1
        Accessible.description:"支持 HEX 字节或 text:文本，留空表示无"
        onActivated:if(term.opened)term.saveOptions()
        onActiveFocusChanged:if(!activeFocus && term.opened)term.saveOptions()
    }
    component Card:Rectangle{Layout.fillWidth:true;Layout.preferredWidth:1;Layout.fillHeight:true;radius:5;color:term.theme.surface;border.color:term.theme.line}
    contentItem:ColumnLayout {
        spacing:0
        Rectangle{
            Layout.fillWidth:true;Layout.preferredHeight:term.shortWindow?35:48;color:term.theme.elevated
            RowLayout{anchors.fill:parent;anchors.leftMargin:14;anchors.rightMargin:12
                Caption{text:term.variableName+" · 自由协议收发终端";color:term.theme.ink;font.pixelSize:16;font.weight:Font.DemiBold;Layout.fillWidth:true;Layout.minimumWidth:0}
                VarAction{objectName:"rawReceiveTab";visible:term.narrow;theme:term.theme;primary:!term.showTransmit;text:"接收";onClicked:term.showTransmit=false}
                VarAction{objectName:"rawSendTab";visible:term.narrow;theme:term.theme;primary:term.showTransmit;text:"发送";onClicked:term.showTransmit=true}
                VarAction{text:"关闭";plain:true;theme:term.theme;onClicked:term.close()}
            }
        }
        RowLayout {
            Layout.fillWidth:true;Layout.leftMargin:15;Layout.rightMargin:15;Layout.preferredHeight:term.shortWindow?38:52;spacing:8
            Caption{text:term.deviceName+" · "+term.route;color:term.theme.accentInk;Layout.maximumWidth:220}
            Caption{text:term.pending?"通道切换中":term.running?"收发中":term.linkOnline?"未开始收发":"设备离线"}
            VarAction{objectName:"rawToggle";theme:term.theme;text:term.running?"停止收发":"开始收发";primary:!term.running;enabled:term.linkOnline && !term.pending
                onClicked:{if(term.running)term.stopRequested()
                    else if(term.saveOptions()){term.feedback="";term.startRequested()}}
            }
            Caption{text:term.scopeDescription;Layout.fillWidth:true;wrapMode:Text.Wrap}
        }
        Flickable{
            id:terminalScroll;objectName:"rawPanelScroll"
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.leftMargin:15;Layout.rightMargin:15
            contentWidth:width;contentHeight:Math.max(height,188);clip:true
            flickableDirection:Flickable.VerticalFlick;boundsBehavior:Flickable.StopAtBounds
            ScrollBar.vertical:ScrollBar{policy:terminalScroll.contentHeight>terminalScroll.height?ScrollBar.AlwaysOn:ScrollBar.AlwaysOff}
            FocusReveal{viewport:terminalScroll}
            RowLayout{
                width:terminalScroll.width-(terminalScroll.contentHeight>terminalScroll.height?12:0);height:terminalScroll.contentHeight;spacing:10
                Card{
                    visible:!term.narrow||!term.showTransmit
                    ColumnLayout{
                        anchors.fill:parent;anchors.margins:11;spacing:6
                        RowLayout{Layout.fillWidth:true;Caption{text:"接收 · "+term.receivedBytes+" B";color:term.theme.ink;font.weight:Font.DemiBold;Layout.fillWidth:true}FormatPicker{id:rxMode;onActivated:{if(term.hasLiveFrame)term.lastFrame=currentIndex===1?term.lastHex:term.lastText;term.saveOptions()}}VarAction{text:"清空";theme:term.theme;pad:8;enabled:!!term.lastFrame||term.receivedBytes>0;onClicked:{term.clearRequested();term.lastFrame="";term.hasLiveFrame=false;term.receivedBytes=0}}}
                        GridLayout{
                            Layout.fillWidth:true;columns:2;columnSpacing:7;rowSpacing:3
                            Caption{text:"起始符"}Caption{text:"结束符"}
                            Marker{id:rxStart;Accessible.name:"接收起始符"}
                            Marker{id:rxEnd;Accessible.name:"接收结束符"}
                        }
                        WorkbenchCheckBox{id:splitBox;theme:term.theme;text:"按分隔符分条";checked:true;onToggled:term.saveOptions()}
                        Rectangle{Layout.fillWidth:true;Layout.fillHeight:true;radius:4;color:term.theme.recessed;border.color:term.theme.line
                            ScrollView{anchors.fill:parent;anchors.margins:5;clip:true;TextArea{objectName:"rawLastFrame";readOnly:true;selectByMouse:true;text:term.lastFrame;placeholderText:"等待报文";wrapMode:Text.WrapAnywhere;font.family:term.theme.mono;color:term.theme.ink;background:null}}
                        }
                    }
                }
                Card{
                    visible:!term.narrow||term.showTransmit
                    ColumnLayout{
                        anchors.fill:parent;anchors.margins:11;spacing:6
                        RowLayout{Layout.fillWidth:true;Caption{text:"发送 (TX)";color:term.theme.ink;font.weight:Font.DemiBold;Layout.fillWidth:true}FormatPicker{id:txMode;onActivated:term.saveOptions()}VarAction{text:term.sending?"发送中":"发送帧";theme:term.theme;primary:true;pad:7;enabled:term.running&&!term.sending;onClicked:term.sendFrame()}}
                        GridLayout{
                            Layout.fillWidth:true;columns:2;columnSpacing:7;rowSpacing:3
                            Caption{text:"起始符"}Caption{text:"结束符"}
                            Marker{id:txStart;Accessible.name:"发送起始符"}
                            Marker{id:txEnd;Accessible.name:"发送结束符"}
                        }
                        Caption{text:"待发送数据"}
                        TextArea{id:payloadBox;objectName:"rawPayload";Layout.fillWidth:true;Layout.fillHeight:true;color:term.theme.ink;placeholderTextColor:term.theme.muted;wrapMode:TextEdit.Wrap;placeholderText:"输入待发送的文本或 HEX 字节";font.family:term.theme.mono;font.pixelSize:12;selectByMouse:true;background:Rectangle{color:term.theme.recessed;border.color:term.theme.line;radius:4}}
                    }
                }
            }
        }
        Caption{Layout.fillWidth:true;Layout.leftMargin:15;Layout.rightMargin:15;Layout.topMargin:term.shortWindow?2:7;text:term.feedback||"分隔符支持 HEX 字节或 text:文本，留空表示无。";color:term.invalid?term.theme.amber:term.theme.muted}
        RowLayout{Layout.fillWidth:true;Layout.preferredHeight:term.shortWindow?36:53;Layout.leftMargin:15;Layout.rightMargin:15
            Item{Layout.fillWidth:true}
            VarAction{text:"关闭终端";theme:term.theme;onClicked:term.close()}
            VarAction{text:"保存设置";theme:term.theme;onClicked:if(term.saveOptions())term.feedback="收发设置已保存"}
        }
    }
}
