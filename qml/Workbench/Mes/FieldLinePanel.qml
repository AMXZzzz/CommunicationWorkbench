pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/MesObservations.js" as Observations
import "../../../remote/monitors.js" as Monitors

ColumnLayout {
    id:panel
    required property var monitor
    required property var line
    readonly property var controller:monitor.workflow
    readonly property var stations:line.stations||[]
    readonly property var monitorPlan:Monitors.stationMonitorPlan(line)
    readonly property var states:stations.map(s=>Observations.stationState(monitor.catalog,line,s,monitor.sampleAt))
    readonly property int offlineCount:states.filter(s=>s==="offline").length
    readonly property var lineAlarms:monitor.alarmsFor(line)
    readonly property var alarmsByStation:Observations.stationAlarms(lineAlarms,line.id)
    readonly property int alarmStations:stations.reduce((n,s,i)=>n+(states[i]==="alarm" || alarmsByStation.has(s.id)?1:0),0)
    readonly property bool alerting:lineAlarms.length>0 || states.includes("alarm") || processState==="alarm"
    readonly property string processState:Observations.lineState(monitor.catalog,line,monitor.sampleAt,states)
    readonly property string badge:Observations.commandBadge(monitor.catalog,line,controller.holds,monitor.sampleAt,lineAlarms.length>0,states)
    readonly property int pad:width<550?10:16
    objectName:"fieldPanel_"+line.id
    spacing:0
    component Label:BenchText {theme:panel.monitor.theme}
    component Card:Rectangle {radius:panel.monitor.theme.panelRadius;color:panel.monitor.theme.surface;border.color:panel.monitor.theme.line;border.width:panel.monitor.theme.frameWidth}
    component Divider:Rectangle {Layout.fillWidth:true;implicitHeight:1;color:panel.monitor.theme.line}
    component SectionTitle:RowLayout {
        required property string title
        Layout.fillWidth:true;Layout.leftMargin:panel.pad;Layout.rightMargin:panel.pad;Layout.topMargin:8;spacing:10
        Label{text:parent.title;font.bold:true}
        Divider{}
    }
    component Count:Label {code:true;font.pixelSize:12;font.bold:true}
    Rectangle {
        id:lineHead;objectName:"fieldLineHeader_"+panel.line.id
        Layout.fillWidth:true;implicitHeight:stacked?88:48
        readonly property bool stacked:width<740
        topLeftRadius:monitor.theme.panelRadius;topRightRadius:topLeftRadius
        color:Qt.tint(monitor.theme.surface,Qt.alpha(monitor.theme.elevated,.48))
        readonly property color statusInk:panel.alerting?monitor.theme.red:panel.badge==="部分停机"?monitor.theme.amber:monitor.stateColor(panel.processState)
        readonly property var master:monitor.catalog.byDevice[panel.line.masterDeviceId]
        RowLayout {
            anchors {left:parent.left;right:parent.right;leftMargin:panel.pad;rightMargin:panel.pad+(lineHead.stacked?0:commands.width+16)}
            height:48;spacing:7
            Rectangle {implicitWidth:27;implicitHeight:27;radius:6;color:monitor.theme.accentSoft;border.color:Qt.alpha(monitor.theme.accentInk,.45)
                Glyph{anchors.centerIn:parent;name:"topology";size:16;color:monitor.theme.accentInk}}
            Label {id:lineName;text:panel.line.name;font.bold:true;font.pixelSize:16;Layout.minimumWidth:0;Layout.maximumWidth:panel.width*.32
                HoverHandler{id:nameHover;blocking:false}
                ToolTip.visible:nameHover.hovered && truncated;ToolTip.delay:380;ToolTip.text:text}
            Count{text:String(panel.stations.length)}
            Label{text:"站";secondary:true}
            Label{text:"·";secondary:true}
            Count {readonly property int online:panel.stations.length-panel.offlineCount;text:String(online);color:online?monitor.theme.okInk:monitor.theme.muted}
            Label{text:"在线";secondary:true}
            Rectangle{visible:!!lineHead.master && panel.width>=480;implicitWidth:1;implicitHeight:13;color:monitor.theme.line}
            Label {id:master;Layout.fillWidth:true;Layout.minimumWidth:0;secondary:true
                text:lineHead.master && panel.width>=480?["线主控",lineHead.master.name,lineHead.master.endpoint].filter(Boolean).join(" · "):""
                HoverHandler{id:masterHover;blocking:false}
                ToolTip.visible:masterHover.hovered && truncated;ToolTip.text:text;ToolTip.delay:380}
            Rectangle {implicitWidth:statusRow.implicitWidth+18;implicitHeight:25;radius:13
                color:Qt.alpha(lineHead.statusInk,.10);border.color:Qt.alpha(lineHead.statusInk,.52)
                Row{id:statusRow;anchors.centerIn:parent;spacing:5
                    Rectangle{anchors.verticalCenter:parent.verticalCenter;width:7;height:7;radius:4;color:lineHead.statusInk}
                    Label{objectName:"fieldCommandState";text:panel.badge;font.bold:true;font.pixelSize:12;color:lineHead.statusInk}}}
        }
        RowLayout {
            id:commands
            anchors {right:parent.right;rightMargin:panel.pad;top:parent.top;topMargin:lineHead.stacked?48:8}
            width:lineHead.stacked?lineHead.width-2*panel.pad:304
            height:32;spacing:8
            Repeater {
                model:Object.keys(panel.controller.labels)
                delegate:DisabledTipHost {
                    id:slot
                    required property string modelData
                    Layout.fillWidth:true;Layout.preferredWidth:1;Layout.fillHeight:true
                    disabled:!button.enabled;reason:button.disabledReason
                    MesCommandButton {
                        id:button;anchors.fill:parent
                        objectName:"fieldLine_"+command
                        theme:panel.monitor.theme;command:slot.modelData
                        scopeName:panel.line.name;text:"一键"+panel.controller.labels[command]
                        disabledReason:panel.controller.lineDisabledReason(panel.line,command)
                            || (panel.monitor.canOperate?"":"当前账号没有操作权限，请登录有操作权限的账号")
                        enabled:!disabledReason
                        onClicked:panel.monitor.perform(panel.line,null,command,null,"")
                    }
                }
            }
        }
    }
    Divider {visible:lineInfo.visible}
    MesLineControls {id:lineInfo;objectName:"fieldLineInfo_"+panel.line.id
        monitor:panel.monitor;line:panel.line;metrics:panel.monitorPlan.general;hasParameters:paramRows.count>0
        Layout.fillWidth:true;Layout.leftMargin:panel.pad;Layout.rightMargin:panel.pad
        Layout.topMargin:5;Layout.bottomMargin:hasParameters?0:5}
    Grid {
        id:cards;objectName:"fieldParamGrid_"+panel.line.id
        Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:0
        Layout.leftMargin:panel.pad;Layout.rightMargin:panel.pad;Layout.topMargin:5;Layout.bottomMargin:5
        visible:lineInfo.hasParameters
        spacing:10
        columns:Math.max(1,Math.min(4,paramRows.count,Math.floor((width+spacing)/(270+spacing))))
        readonly property int cardWidth:Math.min(368,Math.floor((width-(columns-1)*spacing)/columns))
        Repeater {
            id:paramRows;model:panel.line?.params || []
            delegate:Card {
                id:param;required property var modelData
                width:cards.cardWidth
                height:content.implicitHeight+20
                readonly property bool wide:width>=308
                readonly property string suffix:panel.line.id+"_"+modelData.id
                readonly property bool isBool:Observations.booleanParameter(monitor.catalog,panel.line,modelData)
                readonly property string draftKey:JSON.stringify([panel.line.id,modelData.id])
                readonly property string draft:monitor.parameterDrafts[draftKey] || ""
                function setDraft(value){
                    monitor.parameterDrafts=Object.assign({},monitor.parameterDrafts,{[draftKey]:value})
                }
                GridLayout {
                    id:content;x:12;y:10;width:parent.width-24
                    columns:param.wide?2:1;columnSpacing:12;rowSpacing:8
                    Label {
                        objectName:"fieldParamLabel_"+param.suffix
                        Layout.fillWidth:!param.wide;Layout.preferredWidth:param.wide?108:-1
                        Layout.minimumWidth:0;font.bold:true
                        text:param.modelData.name+(param.modelData.unit?" ("+param.modelData.unit+")":"")
                        ToolTip.visible:truncated && nameHover.hovered;ToolTip.text:text;HoverHandler{id:nameHover}
                    }
                    RowLayout {
                        Layout.fillWidth:true;spacing:8
                        VarInput {
                            objectName:"fieldParamInput_"+param.suffix;visible:!param.isBool
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            enabled:monitor.canOperate;theme:monitor.theme;Accessible.name:param.modelData.name+"设定值"
                            placeholderText:"新值";text:param.draft;onTextEdited:param.setDraft(text)
                        }
                        WorkbenchComboBox {
                            objectName:"fieldParamBool_"+param.suffix;visible:param.isBool
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            enabled:monitor.canOperate;theme:monitor.theme;Accessible.name:param.modelData.name+"设定值"
                            model:["请选择","OFF","ON"]
                            currentIndex:param.draft==="1"?2:param.draft==="0"?1:0
                            onActivated:index=>param.setDraft(["","0","1"][index])
                        }
                        ShellButton {
                            objectName:"fieldSendParam_"+param.suffix;theme:monitor.theme
                            readonly property bool working:controller.parameterBusy(panel.line.id,param.modelData.id)
                            text:working?"执行中":"下发"
                            Layout.minimumWidth:56
                            Accessible.name:param.modelData.name+"整线下发";primary:true
                            enabled:monitor.canOperate && !working && (param.isBool?["0","1"].includes(param.draft):param.draft.trim()!=="")
                            onClicked:monitor.perform(panel.line,null,"",param.modelData,param.draft)
                        }
                    }
                }
            }
        }
    }
    Divider {}
    Rectangle {
        Layout.fillWidth:true;implicitHeight:flowArea.implicitHeight+20
        color:Qt.alpha(monitor.theme.recessed,monitor.theme.hasWallpaper?.68:.75)
        TopologyDots {anchors.fill:parent;anchors.topMargin:43;ink:Qt.alpha(monitor.theme.borderStrong,.42)}
        Rectangle {width:parent.width;height:43;color:monitor.theme.surface
            Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:monitor.theme.line}}
        ColumnLayout {
            id:flowArea;x:panel.pad;y:10;width:Math.max(1,parent.width-2*panel.pad);spacing:20
            RowLayout {
                id:flowSummary
                readonly property bool showStates:flowArea.width>480
                Layout.fillWidth:true;Layout.preferredHeight:23;spacing:8
                Glyph{name:"topology";size:17;color:monitor.theme.accentInk}
                Label{text:"工艺流";font.bold:true;font.pixelSize:15}
                Rectangle{implicitWidth:stationCount.implicitWidth+12;implicitHeight:19;radius:9;color:monitor.theme.recessed;border.color:monitor.theme.line
                    Label{id:stationCount;anchors.centerIn:parent;text:panel.stations.length+" 站";secondary:true;font.pixelSize:11}}
                Item{Layout.fillWidth:true}
                Repeater {
                    model:["run","stop","alarm"]
                    delegate:RowLayout {
                        id:counter;required property string modelData
                        readonly property int count:modelData==="alarm"?panel.alarmStations:panel.states.filter(s=>s===modelData).length
                        visible:flowSummary.showStates && (modelData!=="alarm" || count>0);spacing:4
                        Rectangle {implicitWidth:6;implicitHeight:6;radius:3;color:monitor.stateColor(counter.modelData)}
                        Label {objectName:"fieldCount_"+counter.modelData;text:({run:"运行",stop:"停机",alarm:"报警"})[counter.modelData]+" "+counter.count
                            font.pixelSize:11;color:counter.modelData==="alarm"?monitor.theme.red:monitor.theme.muted}
                    }
                }
                Label {
                    objectName:"fieldConnections_"+panel.line.id;secondary:true
                    text:(flowSummary.showStates?"·  ":"")+(panel.stations.length-panel.offlineCount)+" 在线  ·  "+panel.offlineCount+" 离线"
                }
            }
            MesStationFlow {
                monitor:panel.monitor;line:panel.line;states:panel.states;alarmsByStation:panel.alarmsByStation
                monitorPlan:panel.monitorPlan
                Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredHeight:implicitHeight;visible:stations.length>0
            }
        }
    }
    Divider {visible:soloSection.visible}
    MesSoloSection {id:soloSection;visible:panel.monitor.canConfigure || solos.length>0
        monitor:panel.monitor;line:panel.line;Layout.fillWidth:true;Layout.leftMargin:panel.pad;Layout.rightMargin:panel.pad
        Layout.topMargin:10;Layout.bottomMargin:10}
    SectionTitle {visible:panel.lineAlarms.length>0;title:"活动报警 · "+panel.lineAlarms.length}
    Repeater {
        model:panel.lineAlarms
        delegate: Card {
            id:alert;required property var modelData;Layout.fillWidth:true;Layout.leftMargin:panel.pad;Layout.rightMargin:panel.pad;Layout.topMargin:5;Layout.bottomMargin:5;implicitHeight:48
            RowLayout {anchors.fill:parent;anchors.margins:10
                Label {Layout.maximumWidth:alert.width*0.36;color:alert.modelData.severity==="alarm"?monitor.theme.red:alert.modelData.severity==="warning"?monitor.theme.amber:monitor.theme.accentInk;text:[alert.modelData.code,alert.modelData.name].filter(Boolean).join(" · ")}
                Label {Layout.fillWidth:true;text:[alert.modelData.stationName,alert.modelData.waiting?"等待读值":alert.modelData.advice].filter(Boolean).join(" · ");secondary:true}
                ShellButton {theme:monitor.theme;text:"详情";onClicked:monitor.showAlarm(alert.modelData)}
                ShellButton {theme:monitor.theme;text:alert.modelData.ackedAt?"已确认":"确认";enabled:monitor.canOperate && !alert.modelData.ackedAt;onClicked:controller.acknowledge(alert.modelData.key,alert.modelData.raisedAt)}}
        }
    }
}
