pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Templates
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: panel
    property bool canConfigure:true
    property bool canOperate:true
    required property var theme
    property var entry: null
    property var lastWrite:null
    property var cadence:null
    property bool online: false
    property bool canDismiss: false
    property string deviceName: ""
    property int byteLength: 0
    property var drafts: ({})
    readonly property string entryIdentity: editingIdentity(entry)
    property string message: ""
    signal dismiss()
    signal editRequested()
    signal trendRequested()
    signal readRequested()
    signal writeRequested(string value)
    signal removeRequested()
    signal rawRequested()
    property bool isRaw: !!entry && entry.kind === "自由协议"
    readonly property bool writable: !!entry && !isRaw && entry.access !== "RO"
    readonly property bool waiting: !!entry && (entry.awaitingRead || (entry.poll && !entry.lastReadAt && !isRaw))
    readonly property string readStatus: !entry || entry.access==="WO" ? "" : !online ? "设备离线"
        : entry.error ? "读取异常" : waiting ? (isRaw ? "等待报文" : "等待读取")
        : !entry.age || entry.age==="—" ? "暂无读数" : (entry.stale ? "陈旧 · " : "更新于 ") + entry.age + " 前"
    color: theme.surface; border.color: theme.line; radius: 9
    function showError(reason) { message = reason }
    function editingIdentity(row) {
        return row ? JSON.stringify([row.key,row.deviceId || row.device,row.address,row.kind,row.byteLength || 2]) : ""
    }
    function clearDrafts() {drafts={};message="";writeBox.text=""}
    function resetField() {
        message="";writeBox.text=drafts[entryIdentity]||"";details.contentY=0
    }
    onEntryIdentityChanged: if (writeBox) resetField()
    Component.onCompleted: resetField()
    component Caption: Text { textFormat:Text.PlainText; font.family: panel.theme.font; font.pixelSize: 12; color: panel.theme.muted }
    component DetailRow: RowLayout {
        property string label
        property string value
        property color ink: panel.theme.ink
        Layout.fillWidth: true; spacing: 6
        Caption { text: parent.label; Layout.fillWidth: true }
        Text { text: parent.value; textFormat:Text.PlainText; color:parent.ink; font.family:panel.theme.mono; font.pixelSize:12; font.weight:Font.DemiBold; elide:Text.ElideRight; Layout.maximumWidth:panel.width*.67 }
    }
    ColumnLayout {
        anchors.fill:parent; anchors.margins:1;spacing:0
        Rectangle {
            Layout.fillWidth:true;Layout.preferredHeight:47;color:panel.theme.elevated
            RowLayout {
                anchors.fill:parent;anchors.leftMargin:15;anchors.rightMargin:13
                Text {text:"变量详情";color:panel.theme.ink;font.family:panel.theme.font;font.pixelSize:15;font.weight:Font.DemiBold;Layout.fillWidth:true}
                VarAction { theme:panel.theme; plain:true; visible:panel.canConfigure;text:"编辑"; enabled:!!panel.entry; pad:6; textInk:panel.theme.accentInk; onClicked:panel.editRequested() }
                VarAction { visible:panel.canDismiss;plain:true;text:"关闭";theme:panel.theme;onClicked:panel.dismiss() }
            }
            Rectangle {width:parent.width;height:1;anchors.bottom:parent.bottom;color:panel.theme.line}
        }
        Caption { visible:!panel.entry;Layout.fillWidth:true;Layout.fillHeight:true;text:"选择变量查看详情";horizontalAlignment:Text.AlignHCenter;verticalAlignment:Text.AlignVCenter }
        Flickable {
            id:details;visible:!!panel.entry;Layout.fillWidth:true;Layout.fillHeight:true;clip:true
            contentWidth:width;contentHeight:form.implicitHeight+34;boundsBehavior:Flickable.StopAtBounds
            ScrollBar.vertical:ScrollBar{policy:ScrollBar.AsNeeded}
            ColumnLayout {
                id:form;x:16;y:14;width:details.width-32;spacing:9
                ColumnLayout {
                    Layout.fillWidth:true;spacing:3
                    Text {text:panel.entry?panel.entry.name:"";textFormat:Text.PlainText;color:panel.theme.ink;font.family:panel.theme.font;font.pixelSize:18;font.weight:Font.DemiBold;wrapMode:Text.Wrap;Layout.minimumWidth:0;Layout.fillWidth:true}
                    Caption {text:panel.deviceName+(panel.entry&&panel.entry.templateName?" · 模板「"+panel.entry.templateName+"」":"");font.pixelSize:11;Layout.fillWidth:true;elide:Text.ElideRight}
                }
                Rectangle {
                    objectName:"variableReadout"
                    Layout.topMargin:5;Layout.fillWidth:true;Layout.preferredHeight:82;radius:7
                    property color tone: !panel.entry ? panel.theme.accentInk : panel.entry.error ? panel.theme.red : panel.entry.stale ? panel.theme.amber : panel.theme.accentInk
                    border.color: Qt.alpha(tone,.42);color:panel.entry&&panel.entry.error?panel.theme.redSoft:panel.entry&&panel.entry.stale?Qt.alpha(tone,.12):panel.theme.accentSoft
                    ColumnLayout {
                        anchors.left:parent.left;anchors.right:parent.right;anchors.margins:13;anchors.verticalCenter:parent.verticalCenter;spacing:2
                        RowLayout {
                            Layout.fillWidth:true
                            Caption {Layout.fillWidth:true;elide:Text.ElideRight;text:panel.isRaw?"最近报文":panel.entry?.error?"错误信息":!panel.online || panel.waiting || panel.entry?.stale?"最近值":"当前值"}
                            Caption {text:panel.readStatus; font.pixelSize:11}
                        }
                        Item {
                            id:sample
                            Layout.fillWidth:true;implicitHeight:42
                            Text {
                                id:reading;objectName:"variableReading"
                                text:panel.entry?.value==null||panel.entry.value===""?"—":panel.entry.value
                                textFormat:Text.PlainText;elide:Text.ElideRight
                                anchors.verticalCenter:parent.verticalCenter
                                width:Math.min(Math.ceil(implicitWidth),Math.max(0,parent.width-(unitLabel.visible?unitLabel.width+6:0)))
                                font.family:panel.theme.mono;font.pixelSize:panel.isRaw||panel.entry?.error?15:34;font.weight:Font.Bold
                                fontSizeMode:Text.HorizontalFit;minimumPixelSize:15;maximumLineCount:1
                                color:!panel.entry?panel.theme.ink:panel.entry.error?panel.theme.red:panel.entry.stale?panel.theme.amber:panel.theme.accentInk
                            }
                            Caption{
                                id:unitLabel;objectName:"variableReadingUnit"
                                text:panel.entry?.error?"":panel.entry?.unit||"";visible:text!==""
                                anchors.left:reading.right;anchors.leftMargin:6;anchors.baseline:reading.baseline
                                width:Math.min(Math.ceil(implicitWidth),Math.floor(parent.width*.28))
                                elide:Text.ElideRight;font.pixelSize:13;font.weight:Font.DemiBold
                            }
                            HoverHandler {id:sampleHover;blocking:false}
                            VariableTooltip {
                                parent:sample;theme:panel.theme;point:panel.entry;inspect:false
                                visible:sample.visible && sampleHover.hovered && (reading.truncated || unitLabel.truncated)
                                readingText:reading.text;unitText:unitLabel.text;diagnostic:panel.readStatus
                            }
                        }
                    }
                }
                VarAction {
                    objectName:"variableTrend";text:"趋势与历史";theme:panel.theme;Layout.fillWidth:true
                    visible:!!panel.entry && panel.entry.access!=="WO" && !panel.isRaw && !["String","StringFp","Hex"].includes(panel.entry.kind)
                    onClicked:panel.trendRequested()
                }
                ColumnLayout {
                    Layout.topMargin:7;Layout.fillWidth:true;spacing:6
                    DetailRow {label:"地址";value:panel.entry?panel.entry.address||"—":"—";ink:panel.theme.accentInk}
                    DetailRow {label:"数据类型";value:panel.entry?panel.entry.kind+(panel.byteLength?" · "+panel.byteLength+"B":"")+(panel.entry.decimals?" · "+panel.entry.decimals+" 位小数":""):"—"}
                    DetailRow {label:"读写权限";value:panel.entry?({RO:"只读 (RO)",RW:"可读写 (RW)",WO:"只写脉冲 (WO)",RAW:"自由协议独占"})[panel.entry.access]||"可读写 (RW)":"—"
                        ink:!panel.entry?panel.theme.ink:panel.entry.access==="RO"?panel.theme.accentInk:panel.entry.access==="WO"?panel.theme.amber:panel.entry.access==="RAW"?(panel.theme.dark?"#b79cf8":"#6d48b3"):panel.theme.okInk}
                    DetailRow {label:panel.isRaw?"接收起止符":"轮询周期";value:!panel.entry?"—":panel.isRaw?(panel.entry.rxStart||"无")+" / "+(panel.entry.rxEnd||"无"):panel.entry.access==="WO"?"只写不轮询":panel.entry.period+" ms（"+(panel.entry.poll?"开启":"已关")+"）"
                        ink:!panel.entry||panel.isRaw||panel.entry.access==="WO"?panel.theme.ink:panel.entry.poll?panel.theme.okInk:panel.theme.muted}
                    DetailRow {visible:!!panel.entry?.poll && !panel.isRaw && panel.entry.access!=="WO"
                        label:"实测均值 / 最慢";value:panel.cadence?.count?panel.cadence.mean+" / "+panel.cadence.max+" ms":"等待连续采样"
                        ink:panel.theme.accentInk}
                    DetailRow {label:"最近读取";value:panel.entry?panel.entry.updated||"—":"—"}
                    DetailRow {visible:panel.writable;label:"最后写入来源";value:panel.lastWrite?.source||"暂无记录";ink:panel.theme.accentInk}
                    DetailRow {visible:panel.writable&&!!panel.lastWrite;label:"写入时间";value:panel.lastWrite?.stamp.slice(5,19)||""}
                    DetailRow {visible:panel.writable&&!!panel.lastWrite;label:"写入值";value:panel.lastWrite?.input||""}
                }
                Rectangle { Layout.topMargin:7;Layout.bottomMargin:3;Layout.fillWidth:true;implicitHeight:1;color:panel.theme.line }
                Caption {visible:panel.writable&&panel.canOperate;text:"写入值"}
                RowLayout {
                    visible:panel.writable&&panel.canOperate;Layout.fillWidth:true;spacing:6
                    VarInput {id:writeBox;objectName:"variableWriteInput";theme:panel.theme;Layout.fillWidth:true;Layout.minimumWidth:42;placeholderText:panel.entry&&panel.entry.kind==="Bool"?"ON / OFF":"输入新值"
                        onTextEdited:{panel.message="";if(panel.writable)panel.drafts[panel.entryIdentity]=text}
                        onAccepted:if(writeButton.enabled)panel.writeRequested(text)
                    }
                    VarAction {id:writeButton;objectName:"variableWriteButton";text:"写入";primary:true;theme:panel.theme;enabled:panel.canOperate && panel.writable && panel.online;onClicked:panel.writeRequested(writeBox.text)}
                }
                Caption {visible:!!panel.entry&&panel.entry.access==="RO";text:"只读变量";font.pixelSize:12}
                Caption {visible:panel.message!=="";text:panel.message;color:panel.theme.red;Layout.fillWidth:true;wrapMode:Text.Wrap}
                Caption {visible:!!panel.entry&&!panel.isRaw&&!panel.canOperate;Layout.fillWidth:true;wrapMode:Text.Wrap;text:"当前为只读模式，请登录有操作权限的账号。"}
                VarAction {text:panel.isRaw?"打开自由协议收发终端":"读取当前值";Layout.topMargin:5;Layout.fillWidth:true;theme:panel.theme;enabled:panel.isRaw?panel.canConfigure:panel.canOperate&&panel.online&&!!panel.entry&&panel.entry.access!=="WO";onClicked:if(panel.isRaw)panel.rawRequested();else panel.readRequested()}
                VarAction {visible:panel.canConfigure;text:panel.entry&&(panel.entry.templateName||panel.entry.templateId)?"删除变量（模板锁定）":"删除变量";theme:panel.theme;danger:true;plain:true;pad:2;enabled:!!panel.entry&&!panel.entry.templateName&&!panel.entry.templateId;onClicked:panel.removeRequested()}
                Caption {visible:fullValue.visible;text:panel.entry?.error?"完整错误信息":"完整读数";font.bold:true}
                TextEdit {
                    id:fullValue;objectName:"variableFullValue"
                    Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:1
                    visible:reading.truncated || unitLabel.truncated
                    text:visible ? [reading.text,unitLabel.text].filter(Boolean).join(" ") : ""
                    textFormat:TextEdit.PlainText;wrapMode:TextEdit.Wrap;readOnly:true;selectByMouse:true
                    color:panel.entry?.error?panel.theme.red:panel.theme.ink;font.family:panel.theme.mono;font.pixelSize:13
                }
                Caption {visible:fullNote.visible;text:"备注";font.bold:true}
                TextEdit {
                    id:fullNote;objectName:"variableFullNote"
                    Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:1
                    text:panel.entry?.note || "";visible:!!text.trim()
                    textFormat:TextEdit.PlainText;wrapMode:TextEdit.Wrap;readOnly:true;selectByMouse:true
                    color:panel.theme.ink;font.family:panel.theme.font;font.pixelSize:13
                }
            }
        }
    }
}
