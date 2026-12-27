pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import Workbench.Primitives

Popup {
    id:center
    objectName:"taskCenter"
    required property var theme
    required property var journal
    property var studio:null
    property bool canOperate:true
    property bool canExport:false
    property string exportMessage:""
    FileDialog {
        id:exportAudit
        title:"导出操作审计";fileMode:FileDialog.SaveFile;defaultSuffix:"csv";nameFilters:["CSV (*.csv)"]
        onAccepted:{
            const failure=center.journal.flush()
            if(failure){center.exportMessage='审计尚未保存完整 · '+failure;return}
            const store=center.journal.store
            const result=store.auditCsv(auditDate.text.trim())
            center.exportMessage=result.error||store.writeText(selectedFile,result.csv)||("已导出 "+result.count+" 条记录")
        }
    }
    readonly property var engine:studio?.engine||null
    readonly property var tasks:studio && engine ? studio.projects.map((p,index)=>({
        id:p.id,index,info:studio.info(index),phase:engine.status(p.id)
    })).filter(t=>t.phase!=="待加载" && (t.phase!=="已停止" || t.info.approved || engine.states[t.id]==="已停止")) : []
    readonly property int running:tasks.filter(t=>t.phase==="运行中").length
    readonly property int errors:tasks.filter(t=>t.phase==="失败" || (t.phase==="运行中" && journal.lastTask(t.id)?.failed)).length
    readonly property int active:tasks.filter(t=>t.phase!=="已停止" && t.phase!=="失败").length
    property string selection:""
    property string requestFilter:""
    onRequestFilterChanged:logList.positionViewAtBeginning()
    property string pending:""
    property string pendingPhase:""
    modal:true;focus:true;anchors.centerIn:parent
    width:Math.min(970,parent.width-36);height:Math.min(710,parent.height-48);padding:18
    background:Rectangle {color:center.theme.surface;border.color:center.theme.borderStrong;radius:10}
    onOpened:{selection="";requestFilter="";pending="";logList.positionViewAtBeginning()}
    onSelectionChanged:{requestFilter="";logList.positionViewAtBeginning()}
    component LabelText:Text {
        textFormat:Text.PlainText;font.family:center.theme.font;font.pixelSize:13
        color:center.theme.ink;elide:Text.ElideRight;verticalAlignment:Text.AlignVCenter
    }
    component Sub:LabelText {color:center.theme.muted;font.pixelSize:12}
    contentItem:ColumnLayout {
        spacing:11
        RowLayout {
            Layout.fillWidth:true;spacing:12
            Glyph {name:"monitor";color:center.theme.accentInk;size:19}
            LabelText {text:"运行中心";font.pixelSize:18;font.bold:true}
            LabelText {text:center.running+" 运行中";color:center.theme.okInk}
            LabelText {visible:center.errors>0;text:center.errors+" 异常";color:center.theme.red}
            Item {Layout.fillWidth:true}
            ShellButton {text:"关闭";theme:center.theme;onClicked:center.close()}
        }
        Sub {text:"任务说明由开发者填写。操作记录来自工作台通讯回执及扩展主动上报。";Layout.fillWidth:true;wrapMode:Text.Wrap}
        ListView {
            id:list
            Layout.fillWidth:true;Layout.preferredHeight:Math.max(54,Math.min(contentHeight,center.height*0.39))
            Layout.minimumHeight:55;spacing:7
            clip:true;model:center.tasks
            ScrollBar.vertical:ScrollBar {}
            LabelText {anchors.centerIn:parent;visible:!list.count;text:"暂无后台任务";color:center.theme.dim}
            delegate:Rectangle {
                id:task
                required property var modelData
                readonly property var dataRow:modelData
                readonly property var info:dataRow.info
                readonly property string phase:dataRow.phase
                readonly property bool started:phase==="运行中"||phase==="启动中"
                readonly property bool selected:center.selection===dataRow.id
                readonly property var last:center.journal.lastTask(dataRow.id)
                readonly property var worker:phase==="运行中"?center.engine?.workers.get(dataRow.id):null
                readonly property color tone:phase==="失败"?center.theme.red:phase==="运行中"?center.theme.okInk:phase==="已停止"?center.theme.dim:center.theme.amber
                width:list.width-10;height:column.implicitHeight+22
                radius:7;border.color:selected?center.theme.accent:center.theme.line
                color:selected?center.theme.accentSoft:center.theme.recessed
                ColumnLayout {
                    id:column
                    anchors.left:parent.left;anchors.right:parent.right;anchors.top:parent.top;anchors.margins:11;spacing:5
                    RowLayout {
                        spacing:8
                        Rectangle {implicitWidth:8;implicitHeight:8;radius:4;color:task.tone}
                        LabelText {text:task.info.name;Layout.maximumWidth:task.width*0.31;font.bold:true;font.pixelSize:14}
                        LabelText {text:task.phase;color:task.tone;font.weight:Font.DemiBold}
                        Sub {Layout.fillWidth:true;text:[task.info.author,task.info.version,task.worker?.actor,task.worker?.since].filter(Boolean).join("  ·  ")}
                        ShellButton {text:task.selected?"全部记录":"查看记录";theme:center.theme;onClicked:center.selection=task.selected?"":task.dataRow.id}
                        ShellButton {
                            visible:center.canOperate && !!task.info.approved;enabled:!["停止中","校验中","等待调试"].includes(task.phase) && !task.worker?.debug
                            text:task.started?"停止":"启动";danger:task.started;theme:center.theme
                            onClicked:{
                                center.pending=task.dataRow.id
                                center.pendingPhase=task.phase
                                confirmText.text="确认"+text+"「"+task.info.name+"」？"+(task.started?"已发出的设备操作无法撤回。":"工程可读写设备，并将在下次启动时自动运行。")
                                confirm.open()
                            }
                        }
                        Sub {visible:!center.canOperate || !task.info.approved && !(task.worker && center.engine.bridge?.canOperate(task.worker) && buttons.count);text:"仅查看"}
                    }
                    LabelText {Layout.fillWidth:true;text:task.info.purpose||"未填写用途";wrapMode:Text.Wrap;elide:Text.ElideNone}
                    Flow {
                        id:commands
                        Layout.fillWidth:true;spacing:6
                        visible:buttons.count>0
                        Repeater {
                            id:buttons
                            model:(center.engine?.bridge?.actions||[]).filter(a=>a.worker===task.worker && !a.group)
                                .map(a=>({key:a.key,id:a.id,title:a.title,busy:a.busy}))
                            delegate:ShellButton {
                                id:shortcut
                                required property var modelData
                                objectName:"extensionButton_"+task.dataRow.id+"_"+modelData.id
                                theme:center.theme
                                enabled:center.canOperate && center.engine.bridge.enabled(modelData)
                                text:modelData.title+(modelData.busy?" · 执行中":"")
                                width:Math.min(commands.width,implicitWidth)
                                contentItem:LabelText {
                                    id:caption;text:shortcut.text;horizontalAlignment:Text.AlignHCenter
                                    color:center.theme.accentInk;font.pixelSize:12
                                }
                                implicitWidth:Math.max(78,caption.implicitWidth+24)
                                onClicked:center.engine.bridge.trigger(modelData)
                            }
                        }
                    }
                    Sub {Layout.fillWidth:true;color:task.last?.failed?center.theme.red:center.theme.muted
                        text:task.last?task.last.stamp.slice(11,19)+"   "+task.last.kind+" · "+task.last.message:"暂无操作"}
                }
            }
        }
        RowLayout {
            LabelText {text:"操作记录";font.bold:true;font.pixelSize:15}
            Sub {Layout.fillWidth:true;text:center.requestFilter?"同一请求 · #"+center.requestFilter:center.selection||"全部来源 · 最近 300 条"}
            TextField {
                id:auditDate;visible:center.canExport;Layout.preferredWidth:118
                text:Qt.formatDate(new Date(),"yyyy-MM-dd");placeholderText:"yyyy-MM-dd"
                Accessible.name:"审计日期";color:center.theme.ink;selectByMouse:true
                background:Rectangle {radius:5;color:center.theme.surface;border.color:center.theme.borderStrong}
            }
            ShellButton {visible:center.canExport;text:"导出审计 CSV";theme:center.theme;onClicked:exportAudit.open()}
            ShellButton {visible:!!center.selection||!!center.requestFilter;theme:center.theme;text:"显示全部";onClicked:{center.selection="";center.requestFilter=""}}
        }
        Sub {visible:center.exportMessage!=="";text:center.exportMessage;Layout.fillWidth:true}
        LabelText {visible:!!center.journal.error;text:"记录保存失败 · "+center.journal.error+(center.journal.unsaved?" · 待写 "+center.journal.unsaved+" 条":"");color:center.theme.red;Layout.fillWidth:true}
        ListView {
            id:logList
            Layout.fillWidth:true;Layout.fillHeight:true;clip:true
            model:center.journal.records
            ScrollBar.vertical:ScrollBar {}
            Sub {visible:!logList.count;text:"暂无操作记录";anchors.centerIn:parent}
            delegate:Rectangle {
                id:row
                required property string stamp
                required property string request
                required property string project
                required property string source
                required property string actor
                required property string ip
                required property string oldValue
                required property string newValue
                required property string kind
                required property string message
                required property bool failed
                visible:center.requestFilter?center.requestFilter===request:!center.selection||center.selection===project
                width:logList.width-10;height:visible?logRow.implicitHeight+16:0
                color:failed?center.theme.redSoft:"transparent"
                Rectangle {width:parent.width;height:1;color:center.theme.line}
                RowLayout {
                    id:logRow;anchors.left:parent.left;anchors.right:parent.right;anchors.leftMargin:6;anchors.rightMargin:6;y:8;spacing:10
                    Sub {text:row.stamp.slice(5,19);font.family:center.theme.mono}
                    LabelText {Layout.preferredWidth:Math.min(205,row.width*0.24);text:row.source+(row.ip && row.ip!=="本机"?" · "+row.ip:row.actor && !row.source.includes(row.actor)?" · "+row.actor:"");wrapMode:Text.Wrap;elide:Text.ElideNone}
                    LabelText {Layout.preferredWidth:66;text:row.kind;color:row.failed?center.theme.red:center.theme.accentInk}
                    LabelText {Layout.fillWidth:true;text:(row.newValue?(row.oldValue||"未知")+" → "+row.newValue+"   "+row.message:row.message)+(row.request?"  #"+row.request:"");wrapMode:Text.Wrap;elide:Text.ElideNone}
                    ShellButton {
                        theme:center.theme;visible:!!row.request && !center.requestFilter
                        text:"同一请求";onClicked:center.requestFilter=row.request
                    }
                }
            }
        }
    }
    Dialog {
        id:confirm
        parent:Overlay.overlay;anchors.centerIn:parent;modal:true;width:Math.min(400,parent.width-24);padding:18
        background:Rectangle{color:center.theme.surface;radius:8;border.color:center.theme.borderStrong}
        contentItem:ColumnLayout {
            spacing:16
            LabelText {id:confirmText;Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone}
            RowLayout {
                Item {Layout.fillWidth:true}
                ShellButton {text:"取消";theme:center.theme;onClicked:confirm.close()}
                ShellButton {text:"确认";theme:center.theme;primary:true;onClicked:{
                    const t=center.tasks.find(task=>task.id===center.pending)
                    if(center.canOperate && t && t.phase===center.pendingPhase)center.engine.operatorToggle(t.index)
                    confirm.close()
                }}
            }
        }
    }
}
