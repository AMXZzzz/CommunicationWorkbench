pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/BindingCatalog.js" as Bindings
import "../Domain/MonitorValues.js" as Values
import "../Domain/MesObservations.js" as Observations

Item {
    id: monitor
    property bool canConfigure:true
    property bool canOperate:true
    property string actor:""
    property int loginEpoch:0
    function revokeOperator(){
        ++loginEpoch
        if(controller)controller.revokeExpired()
    }
    onActorChanged:revokeOperator()
    onCanOperateChanged:if(!canOperate)revokeOperator()
    function operatorLease(){
        const epoch=loginEpoch
        return {name:actor?"MES · "+actor:"MES 控制",actor,desktop:true,
                valid:()=>monitor.canOperate && epoch===monitor.loginEpoch}
    }
    required property var theme
    property var lines: []
    property var devices: []
    property var rows: []
    property int readingRevision: 0
    property var configuredRows: rows
    property var rowPositions: null
    property bool activeWorkspace:false
    property var historyStore:null
    property var historySeed:[]
    property var submitWrite:null
    property var requestConnection:null
    signal notify(string message,string level)
    function resetView(){confirmDialog.close();alarms.close();frozen=null;showSolos=true;collapsedSolos={};parameterDrafts={}}
    property MesWorkflow workflow:MesWorkflow {
        lines:monitor.lines;devices:monitor.devices;rows:monitor.rows;readingRevision:monitor.readingRevision;rowPositions:monitor.rowPositions
        activeWorkspace:monitor.activeWorkspace;historyStore:monitor.historyStore;historySeed:monitor.historySeed
        submitWrite:monitor.submitWrite;requestConnection:monitor.requestConnection
        onNotify:(message,level)=>monitor.notify(message,level)
    }
    readonly property var controller:workflow
    readonly property int visibleReceiptSerial: receipt.visible ? receipt.serial : 0
    readonly property real receiptClearance: receipt.visible ? receipt.height + receipt.anchors.bottomMargin + receipt.detailHeight : 0
    signal navigate(string page)
    signal configureLine(string lineId)
    signal configureVariables(string deviceId)
    signal inspectVariable(string deviceId, string key)
    signal guideJump(var guide)
    function followGuide(guide) {
        if (!guide) return
        guideJump(guide)
        navigate(guide.page)
    }
    function resumeSolo(){soloDialog.resume()}
    signal soloEdited(string lineId,string soloId,var binding)
    signal soloRemoved(string lineId,string soloId)
    property string selectedLineId: ""
    readonly property int selectedIndex: lines.length ? Math.max(0,lines.findIndex(l=>l.id===selectedLineId)) : -1
    readonly property var selectedLine: lines[selectedIndex] || null
    onLinesChanged:Qt.callLater(function(){linePicker.currentIndex=monitor.selectedIndex})
    property var frozen:null
    property bool showSolos:true
    property var collapsedSolos:({})
    function solosVisible(id){return Object.hasOwnProperty.call(collapsedSolos,id)?!collapsedSolos[id]:showSolos}
    function toggleSolos(id){collapsedSolos=Object.assign({},collapsedSolos,{[id]:solosVisible(id)})}
    property bool showAllLines:false
    readonly property var displayedLines:showAllLines ? lines : selectedLine ? [selectedLine] : []
    property var parameterDrafts:({})
    function toggleFreeze(){
        if (frozen) { frozen=null; return }
        const live=controller.catalog
        frozen={catalog:Bindings.create(live.devices,live.rows.map(row=>Object.assign({},row)),live.positions),at:Date.now()}
    }
    readonly property var catalog: frozen?.catalog || controller.catalog
    readonly property double sampleAt: frozen?.at || controller.downtime[selectedLine?.id]?.at || Date.now()
    readonly property var overview: { void monitor.readingRevision; return Observations.overview(catalog,lines,sampleAt) }
    readonly property var onlineIds: new Set(catalog.devices.filter(d=>d.online).map(d=>d.id))
    function liveValue(key,owner){
        void monitor.readingRevision
        const r=Bindings.point(catalog,key,owner,"read")
        if(!r || !onlineIds.has(owner) || r.error || r.stale || r.awaitingRead || !r.lastReadAt)return ""
        if(r.poll && !Observations.freshReading(r,sampleAt))return ""
        return String(r.lastReadValue??"")
    }
    function alarmsFor(line) {
        return controller.activeAlarms.filter(a=>a.lineId===line.id)
    }
    readonly property int alarmCount: controller.activeAlarms.length
    function showAlarm(alarm){alarms.showAlarm(alarm)}
    onVisibleChanged:if(!visible && alarms?.visible)alarms.close()
    function openSolo(lineId,soloId,record){if(!canConfigure)return;soloDialog.showFor(lineId,soloId,record)}
    function stateColor(state){
        return ({offline:theme.offlineInk,unknown:theme.muted,run:theme.okInk,stop:theme.amber,alarm:theme.red})[state]
    }
    component Label: BenchText {theme:monitor.theme}
    component Card: Rectangle {radius:7;color:monitor.theme.workspacePanel;border.color:monitor.theme.line}
    property string confirmTitle: ""
    property string confirmText: ""
    property string confirmScope: ""
    property bool confirmingReset: false
    property var confirmAction: null
    function perform(line,station,command,param,value,alarmScope){
        if(!canOperate)return
        const issuer=operatorLease()
        const lineId=line.id, stationId=station?.id||""
        const list=()=>controller.targets(lineId,stationId,command,value,param?.id)
        const preview=list(), expected=JSON.stringify(preview)
        const writeParameter=confirmed=>controller.parameter(lineId,param.id,value,confirmed,group=>{
            const key=JSON.stringify([lineId,param.id])
            if(group.postError || group.success!==group.total || monitor.parameterDrafts[key]!==value)return
            const drafts=Object.assign({},monitor.parameterDrafts)
            delete drafts[key];monitor.parameterDrafts=drafts
        },issuer)
        const run=()=>{
            if(!issuer.valid())return
            if(JSON.stringify(list())!==expected){notify("目标配置已改变，请重新核对","WRN");return}
            const error=param?writeParameter(true):controller.execute(lineId,stationId,command,true,alarmScope,issuer)
            if(error)notify(error,"WRN")
        }
        if(command==="stop"){run();return}
        if(command==="reset"){
            const reason=controller.resetReview(lineId,stationId,alarmScope)
            if(reason){notify(reason,"WRN");return}
        }
        if(!preview.some(t=>t.wire)){notify("未绑定可写点位，请在产线配置选择对应工站变量","WRN");return}
        const running=param?(controller.lineBy(lineId)?.stations||[]).filter(s=>Observations.stationState(controller.catalog,line,s,Date.now())==="run"):[]
        if(param && !running.length){
            const error=writeParameter(false)
            if(error)notify(error,"WRN")
            return
        }
        const actions=controller.describeTargets(preview,command,stationId)
        confirmingReset=command==="reset"
        confirmTitle="确认"+(param?"下发 "+param.name:controller.labels[command])
        confirmScope=controller.scopeName(line,station)
        if(param)actions.unshift(param.name+" → "+value.trim()+(param.unit?" "+param.unit:"")+" · 运行中："+running.map(s=>Observations.stationName(controller.catalog,s)).join("、"))
        confirmText=actions.join("\n")
        confirmAction=run
        confirmDialog.open()
    }
    MesAlarmDialog{id:alarms;canOperate:monitor.canOperate;objectName:"mesAlarmDrawer";viewport:monitor;theme:monitor.theme;workflow:controller
        onResetRequested:(lineId,stationId,occurrence)=>{
            const line=controller.lineBy(lineId),station=controller.stationBy(line,stationId)
            if(!line || (stationId && !station)){monitor.notify("复位对象已移除","WRN");return}
            monitor.perform(line,station,"reset",null,"",{occurrence:occurrence})
        }}
    WorkbenchPopup {
        theme: monitor.theme
        id:confirmDialog;objectName:"fieldConfirm";parent:Overlay.overlay;anchors.centerIn:parent
        z:alarms.z+1
        width:Math.min(520,parent?parent.width-32:520);height:confirmForm.implicitHeight+36;padding:18
        modal:true;focus:true;closePolicy:Popup.CloseOnEscape
        background:Rectangle{radius:8;color:monitor.theme.surface;border.color:monitor.theme.borderStrong}
        scrimColor: "#7004070A"
        onAboutToShow:confirmCancel.forceActiveFocus()
        onAboutToHide:monitor.confirmAction=null
        contentItem:ColumnLayout {
            id:confirmForm;spacing:12
            RowLayout {
                Layout.fillWidth:true;spacing:8
                Rectangle {readonly property color ink:monitor.confirmingReset?monitor.theme.amber:monitor.theme.accentInk
                    implicitWidth:30;implicitHeight:30;radius:7;color:Qt.alpha(ink,.13);border.color:Qt.alpha(ink,.45)
                    Glyph {anchors.centerIn:parent;name:monitor.confirmingReset?"refresh":"send";color:parent.ink;size:17}}
                Label {Layout.fillWidth:true;text:monitor.confirmTitle;font.pixelSize:18;font.bold:true}
            }
            Label {Layout.fillWidth:true;text:monitor.confirmScope;wrapMode:Text.Wrap;elide:Text.ElideNone;font.bold:true}
            Flickable {
                Layout.fillWidth:true;Layout.preferredHeight:Math.min(targetText.implicitHeight,Math.max(70,monitor.height-240),320)
                clip:true;contentHeight:targetText.implicitHeight;contentWidth:width
                boundsBehavior:Flickable.StopAtBounds;ScrollBar.vertical:ScrollBar{}
                Label{id:targetText;width:parent.width-12;wrapMode:Text.Wrap;elide:Text.ElideNone;text:monitor.confirmText}
            }
            Label {Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone;secondary:true
                text:monitor.confirmingReset?"复位可能清除设备已锁存的故障。请确认故障原因已排除，设备可以安全复位。":"将向现场设备下发，请确认设备周围安全。"}
            RowLayout {
                Layout.alignment:Qt.AlignRight;spacing:7
                ShellButton {id:confirmCancel;objectName:"fieldConfirmCancel";theme:monitor.theme;text:"取消";onClicked:confirmDialog.close()}
                ShellButton {objectName:"fieldConfirmAccept";theme:monitor.theme;text:monitor.confirmingReset?"确认复位":"确认下发";primary:true
                    onClicked:{const run=monitor.confirmAction;monitor.confirmAction=null;confirmDialog.close();if(run)run()}}
            }
        }
    }
    SoloBindingDialog {
        id:soloDialog;objectName:"fieldSoloDialog";theme:monitor.theme;devices:monitor.devices;variableRows:monitor.configuredRows
        lineConfig:monitor.lines.find(l=>l.id===soloDialog.lineId)||null
        lineName:monitor.lines.find(l=>l.id===soloDialog.lineId)?.name || ""
        onSaved:(lineId,soloId,binding)=>monitor.soloEdited(lineId,soloId,binding)
        onRemoved:(lineId,soloId)=>monitor.soloRemoved(lineId,soloId)
        onNavigate:page=>monitor.navigate(page)
        onConfigureVariables:deviceId=>monitor.configureVariables(deviceId)
    }
    ColumnLayout {
        anchors.fill:parent;spacing:0
        BenchToolbar {
            Layout.fillWidth:true;theme:monitor.theme;title:"MES 监控"
            color:monitor.frozen ? Qt.tint(theme.surface,Qt.alpha(theme.amber,0.09)) : theme.surface
            WorkbenchComboBox { theme:monitor.theme;
                id:linePicker;objectName:"fieldLinePicker";visible:monitor.lines.length>0;model:monitor.lines;textRole:"name"
                Layout.preferredWidth:monitor.width<560?112:166;Accessible.name:"监控产线"
                onActivated:index=>{monitor.selectedLineId=monitor.lines[index].id;monitor.showAllLines=false}
            }
            Item {Layout.fillWidth:true;visible:!monitor.frozen}
            Label {visible:!monitor.frozen && monitor.width>1080 && !!monitor.selectedLine;secondary:true
                color:monitor.overview.live?monitor.theme.okInk:monitor.theme.amber
                text:monitor.overview.period?(monitor.overview.live?"最新读值 ":"采集超时 ")+(monitor.overview.latest?Qt.formatTime(new Date(monitor.overview.latest),"hh:mm:ss"):""):"未开启轮询"}
            ShellButton {objectName:"fieldFreeze";visible:!monitor.frozen;theme:monitor.theme;text:"冻结读数";onClicked:monitor.toggleFreeze()}
            // Keep the snapshot warning inside the toolbar so controls below never move.
            Item {
                id:frozenBanner
                objectName:"fieldFrozenBanner"
                visible:!!monitor.frozen
                Layout.fillWidth:true
                implicitWidth:resume.implicitWidth
                implicitHeight:resume.implicitHeight
                readonly property string stamp:monitor.frozen ? Qt.formatTime(new Date(monitor.frozen.at),"HH:mm:ss") : ""
                readonly property string warning:"读数已冻结 "+stamp+" · 画面不会随现场变化，请勿据此判断实时设备状态"
                readonly property bool compact:monitor.width<850
                Row {
                    visible:!frozenBanner.compact
                    anchors.right:resume.left;anchors.rightMargin:10;anchors.verticalCenter:parent.verticalCenter
                    spacing:6
                    Glyph {anchors.verticalCenter:parent.verticalCenter;name:"alert";size:15;color:monitor.theme.amber}
                    Label {
                        color:monitor.theme.amber;font.bold:true;secondary:true
                        text:frozenBanner.width>=510 ? frozenBanner.warning : "读数已冻结 "+frozenBanner.stamp
                        ToolTip.visible:hover.hovered;ToolTip.text:frozenBanner.warning
                        HoverHandler {id:hover}
                    }
                }
                ShellButton {
                    id:resume;objectName:"fieldUnfreezeNow"
                    anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter
                    theme:monitor.theme;warn:true;selected:true
                    text:frozenBanner.compact ? "已冻结 "+frozenBanner.stamp+" 恢复实时" : "恢复实时"
                    Accessible.description:frozenBanner.warning
                    ToolTip.visible:hovered;ToolTip.text:frozenBanner.warning
                    onClicked:monitor.toggleFreeze()
                }
            }
            ShellButton {objectName:"fieldToggleSolos";theme:monitor.theme;visible:monitor.displayedLines.some(l=>l.solos?.length)
                text:monitor.showSolos?"收起离散设备":"展开离散设备";onClicked:{monitor.showSolos=!monitor.showSolos;monitor.collapsedSolos={}}}
            ShellButton {theme:monitor.theme;objectName:"fieldAlarmHistory";danger:monitor.alarmCount>0;selected:monitor.alarmCount>0;text:monitor.alarmCount?"活动报警 "+monitor.alarmCount:"报警记录 "+controller.history.length;onClicked:monitor.showAlarm(null)}
            ShellButton {objectName:"fieldConfigureLine";theme:monitor.theme;visible:monitor.canConfigure;text:"配置产线"
                onClicked:monitor.configureLine(monitor.selectedLine?.id || "")}
        }
        Repeater {
            model:monitor.lines.filter(l=>controller.holds.some(h=>h.lineId===l.id))
            delegate:RowLayout {
                required property var modelData;Layout.fillWidth:true;Layout.leftMargin:16;Layout.rightMargin:16
                readonly property var held:controller.holds.filter(h=>h.lineId===modelData.id)
                readonly property double now:controller.downtime[modelData.id]?.at || Date.now()
                Label {Layout.fillWidth:true;color:monitor.theme.amber
                    text:modelData.name+" · 保持 "+Observations.duration(Math.max(0,now-Math.min(...held.map(h=>h.since))))+"   "+held.map(h=>controller.holdStatus(h,now)).join("、")
                    ToolTip.visible:holdHover.hovered;ToolTip.text:text;HoverHandler{id:holdHover}}
                ShellButton {theme:monitor.theme;enabled:monitor.canOperate;text:"撤销保持";onClicked:controller.cancelHold(modelData.id)}
            }
        }
        Flickable {
            id:scroll;Layout.fillWidth:true;Layout.fillHeight:true;clip:true;contentWidth:width;contentHeight:body.implicitHeight+32
            ScrollBar.vertical:ScrollBar{}
            ColumnLayout {
                id:body;x:16;y:16;width:scroll.width-32;spacing:14
                readonly property var monitorView:monitor
                Card {
                    visible:!monitor.selectedLine;Layout.fillWidth:true;implicitHeight:126
                    ColumnLayout {anchors.centerIn:parent;spacing:10
                        Label {Layout.alignment:Qt.AlignHCenter;text:"还没有配置现场产线";font.bold:true;font.pixelSize:16}
                        ShellButton {Layout.alignment:Qt.AlignHCenter;theme:monitor.theme;visible:monitor.canConfigure;text:"新建或导入产线";onClicked:monitor.navigate("lines")}
                    }
                }
                ColumnLayout {
                    visible:!!monitor.selectedLine;Layout.fillWidth:true;spacing:14
                    BenchPanel {
                        id:summary; objectName:"fieldOverview"; theme:monitor.theme
                        Layout.fillWidth:true; implicitHeight:44
                        color:theme.surface
                        readonly property var values:[monitor.lines.length,monitor.overview.solos,
                            monitor.overview.stations+monitor.overview.solos,monitor.overview.running,monitor.overview.offline]
                        Row {
                            anchors.fill:parent; anchors.margins:summary.border.width
                            Repeater {
                                model:["产线","离散设备","设备合计","运行中","离线 / 陈旧"]
                                delegate:Item {
                                    id:metric; required property int index; required property string modelData
                                    width:parent.width/5; height:parent.height
                                    Rectangle {visible:metric.index>0;width:1;height:parent.height-16;anchors.verticalCenter:parent.verticalCenter;color:monitor.theme.line}
                                    Row {
                                        x:12;anchors.verticalCenter:parent.verticalCenter;spacing:8
                                        Label {text:metric.modelData;secondary:true;anchors.verticalCenter:parent.verticalCenter}
                                        Label {text:summary.values[metric.index];font.bold:true;code:true;font.pixelSize:16
                                            color:metric.index===3?monitor.theme.okInk:metric.index===4&&summary.values[4]>0?monitor.theme.amber:monitor.theme.ink}
                                    }
                                }
                            }
                        }
                    }
                    Flow {
                        visible:monitor.lines.length>1;Layout.fillWidth:true;Layout.preferredHeight:implicitHeight;spacing:6
                        ShellButton {objectName:"fieldExpandAll";theme:monitor.theme;text:monitor.showAllLines?"聚焦当前产线":"展开全部产线";selected:monitor.showAllLines
                            onClicked:monitor.showAllLines=!monitor.showAllLines}
                        Repeater {
                            model:monitor.lines
                            delegate:ShellButton{
                                id:lineTab;objectName:"fieldLineTab_"+modelData.id
                                required property var modelData;theme:monitor.theme;selected:monitor.selectedLine?.id===modelData.id
                                readonly property int activeAlarmCount:controller.activeAlarms.filter(a=>a.lineId===modelData.id).length
                                readonly property string status:Observations.commandBadge(monitor.catalog,modelData,controller.holds,monitor.sampleAt,activeAlarmCount>0)
                                text:modelData.name+" · "+status+(activeAlarmCount?" · "+activeAlarmCount+" 警":"")
                                onClicked:{monitor.selectedLineId=modelData.id;linePicker.currentIndex=monitor.selectedIndex;monitor.showAllLines=false}
                            }
                        }
                    }
                    Column {
                        id:lineStack;Layout.fillWidth:true;spacing:14
                        Repeater {
                            model:monitor.displayedLines
                            delegate:BenchPanel {
                                id:lineFrame
                                required property var modelData
                                objectName:"fieldLineFrame_"+modelData.id
                                theme:body.monitorView.theme; radius:Math.min(13,theme.panelRadius+5)
                                border.color:lineContents.alerting?Qt.alpha(theme.red,.65):theme.borderStrong
                                width:lineStack.width; implicitHeight:lineContents.implicitHeight+2*border.width
                                FieldLinePanel {
                                    id:lineContents; x:lineFrame.border.width; y:lineFrame.border.width
                                    width:Math.max(0,lineFrame.width-2*lineFrame.border.width)
                                    monitor:body.monitorView; line:lineFrame.modelData
                                    Component.onCompleted: ensurePolished()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    MesOutcomeBar {
        id:receipt
        theme:monitor.theme;outcome:monitor.controller.lastOutcome
        anchors { horizontalCenter:parent.horizontalCenter; bottom:parent.bottom; bottomMargin:14 }
        width:Math.min(implicitWidth, Math.max(0, monitor.width-32))
        z:50
    }
}
