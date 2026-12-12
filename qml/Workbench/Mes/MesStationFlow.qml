pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/BindingCatalog.js" as Bindings
import "../Domain/MesObservations.js" as Observations

Flickable {
    id: track
    required property var monitor
    required property var line
    required property var states
    required property var alarmsByStation
    readonly property var theme:monitor.theme
    readonly property var stations:line.stations || []
    readonly property int gap:26
    readonly property bool overflows:contentWidth>width
    readonly property bool animateFlow:visible && theme.motionEnabled && !monitor.frozen
        && states.some((s,i)=>s==="run" && states[i+1]==="run")
    property real flowPhase:0
    NumberAnimation on flowPhase {from:0;to:7;duration:525;loops:Animation.Infinite;running:track.animateFlow}
    objectName:"fieldStationFlow_"+line.id
    contentWidth:nodes.implicitWidth; contentHeight:height
    implicitHeight:nodes.implicitHeight+(overflows?15:6)
    clip:true; interactive:overflows
    flickableDirection:Flickable.HorizontalFlick; boundsBehavior:Flickable.StopAtBounds
    ScrollBar.horizontal:ScrollBar {policy:track.overflows?ScrollBar.AlwaysOn:ScrollBar.AlwaysOff}
    function reveal(card) {
        if (card.x<contentX) contentX=card.x
        else if (card.x+card.width>contentX+width) contentX=Math.max(0,card.x+card.width-width)
    }
    Row {
        id:nodes; y:3; spacing:track.gap
        Repeater {
            model:track.stations
            delegate:Rectangle {
                id:card
                required property var modelData
                required property int index
                readonly property var device:track.monitor.catalog.byDevice[modelData.deviceId]
                readonly property string stationName:Observations.stationName(track.monitor.catalog,modelData) || device?.name || ""
                readonly property string operatingState:track.states[index] || "unknown"
                readonly property color stateInk:track.monitor.stateColor(operatingState)
                readonly property string code:({run:"RUN",stop:"STOP",alarm:"ALARM",offline:"OFFLINE",unknown:"状态未知"})[operatingState]
                readonly property string hint:Observations.stationHint(track.monitor.catalog,track.line,modelData,track.monitor.sampleAt)
                readonly property var point:Bindings.point(track.monitor.catalog,modelData.valueKey,modelData.deviceId,"read")
                readonly property string reading:track.monitor.liveValue(modelData.valueKey,modelData.deviceId)
                readonly property string detail: {
                    const valueInfo = reading !== "" ? [point?.name || point?.address, reading, point?.unit].filter(Boolean).join(" ")
                                    : modelData.valueKey && !point ? "主显变量已失效" : ""
                    return [hint, valueInfo].filter(Boolean).join(" · ")
                }
                readonly property var alarms:track.alarmsByStation.get(modelData.id) || []
                readonly property var holds:track.monitor.workflow.holds.filter(h=>h.lineId===track.line.id && h.stationId===modelData.id)
                readonly property bool inView:x+width+track.gap>track.contentX && x<track.contentX+track.width
                readonly property bool alerting:operatingState==="alarm" || alarms.length>0
                readonly property color edgeInk:alerting?(operatingState==="alarm"?track.theme.red:badge.ink):stateInk
                objectName:"fieldStation_"+modelData.id
                width:track.width<540 ? 222 : 242; height:158; radius:Math.min(11,track.theme.panelRadius+3)
                color:hover.hovered?track.theme.elevated:track.theme.surface
                border.color:activeFocus?track.theme.accentInk:alerting?Qt.alpha(edgeInk,.78)
                    :operatingState==="stop"?Qt.alpha(stateInk,.48):hover.hovered?track.theme.borderStrong:track.theme.line
                border.width:activeFocus?2:track.theme.frameWidth
                activeFocusOnTab:true; onActiveFocusChanged:if(activeFocus)track.reveal(card)
                Accessible.role:Accessible.Grouping; Accessible.name:[stationName,code,detail].filter(Boolean).join("，")
                HoverHandler {id:hover; blocking:false}
                Behavior on color {enabled:track.theme.motionEnabled;ColorAnimation {duration:track.theme.feedbackDuration}}
                StationConnector {
                    objectName:"fieldStationLink_"+card.modelData.id
                    anchors.left:parent.right; anchors.verticalCenter:parent.verticalCenter; width:track.gap
                    visible:card.index+1<track.stations.length
                    dashed:card.operatingState==="run" && track.states[card.index+1]==="run"
                    ink:dashed?track.theme.okInk:track.theme.dim
                    phase:dashed && card.inView && track.animateFlow?track.flowPhase:0
                }
                Rectangle {
                    id:head; anchors {left:parent.left;right:parent.right;top:parent.top;margins:card.border.width}
                    height:36; topLeftRadius:card.radius-card.border.width; topRightRadius:topLeftRadius
                    readonly property color headBase:Qt.tint(track.theme.surface,Qt.alpha(track.theme.recessed,.55))
                    gradient:Gradient {orientation:Gradient.Horizontal
                        GradientStop {position:0;color:card.alerting?Qt.tint(head.headBase,Qt.alpha(card.edgeInk,.20)):head.headBase}
                        GradientStop {position:.78;color:head.headBase}}
                    Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:card.alerting?Qt.alpha(card.edgeInk,.36):track.theme.line}
                    RowLayout {
                        anchors.fill:parent;anchors.leftMargin:8;anchors.rightMargin:8;spacing:6
                        Item {implicitWidth:4;implicitHeight:19
                            Rectangle {anchors.centerIn:parent;width:7;height:19;radius:3.5
                                color:Qt.alpha(card.stateInk,card.operatingState==="offline" || card.operatingState==="unknown" ? 0 : .15)}
                            Rectangle {anchors.centerIn:parent;width:3;height:15;radius:1.5;color:card.stateInk}}
                        Rectangle {implicitWidth:27;implicitHeight:19;radius:4;color:track.theme.recessed;border.color:track.theme.borderStrong
                            BenchText {anchors.centerIn:parent;theme:track.theme;code:true;font.pixelSize:11;font.bold:true;text:String(card.index+1).padStart(2,"0")}}
                        BenchText {id:nameLabel;Layout.fillWidth:true;Layout.minimumWidth:0;theme:track.theme;text:card.stationName;font.bold:true;font.pixelSize:14
                            HoverHandler{id:nameHover;blocking:false}
                            ToolTip.visible:nameLabel.visible && nameHover.hovered && truncated;ToolTip.text:text;ToolTip.delay:400}
                        StationAlarmBadge {
                            id:badge; objectName:"fieldStationAlarms_"+card.modelData.id
                            theme:track.theme;alarms:card.alarms;animate:card.inView;interactive:true
                            Layout.preferredWidth:Math.min(implicitWidth,head.width*.44)
                            onActiveFocusChanged:if(activeFocus)track.reveal(card)
                            onActivated:if(alarms.length)track.monitor.showAlarm(alarms[0])
                        }
                    }
                }
                ColumnLayout {
                    anchors {left:parent.left;right:parent.right;top:head.bottom;bottom:footer.top;leftMargin:11;rightMargin:11;topMargin:5;bottomMargin:6}
                    spacing:4
                    RowLayout {
                        Layout.fillWidth:true;spacing:5
                        Glyph {name:"devices";size:13;color:track.theme.dim}
                        Rectangle {implicitWidth:6;implicitHeight:6;radius:3;color:track.theme.protocolColor(card.device?.protocol||"")}
                        BenchText {
                            id:protocolLabel; objectName:"fieldProtocol_"+card.modelData.id
                            Layout.fillWidth:true;Layout.minimumWidth:0;theme:track.theme;code:true;secondary:true
                            text:card.device?.protocol||"未绑定设备"
                            readonly property string description:card.device
                                ? [card.device.name,card.device.protocol,card.device.endpoint].filter(Boolean).join(" · ") : text
                            HoverHandler{id:deviceHover;blocking:false}
                            ToolTip.visible:protocolLabel.visible && deviceHover.hovered && (truncated || description!==text)
                            ToolTip.delay:400; ToolTip.text:description
                        }
                    }
                    Rectangle {
                        id:readoutBox;Layout.fillWidth:true;implicitHeight:30;radius:5;color:track.theme.recessed;border.color:track.theme.line
                        RowLayout {
                            anchors.fill:parent;anchors.leftMargin:8;anchors.rightMargin:8;spacing:5
                            Rectangle {implicitWidth:7;implicitHeight:7;radius:4;color:card.stateInk}
                            BenchText {theme:track.theme;text:card.code;code:true;font.pixelSize:12;font.bold:true;color:card.stateInk}
                            BenchText {id:readoutLabel;objectName:"fieldReadout_"+card.modelData.id;Layout.fillWidth:true;Layout.minimumWidth:0;theme:track.theme
                                text:card.reading!==""?card.reading:(card.hint||"—");code:card.reading!=="";font.bold:card.reading!=="";font.pixelSize:12
                                horizontalAlignment:Text.AlignRight;color:card.reading!==""?track.theme.ink:track.theme.muted}
                            BenchText {visible:card.reading!=="" && !!card.point?.unit;Layout.maximumWidth:45;theme:track.theme;text:card.point?.unit||"";secondary:true;font.pixelSize:10}
                        }
                        HoverHandler{id:detailHover;blocking:false}
                        ToolTip.visible:readoutBox.visible && detailHover.hovered && card.detail.length>0
                            && (readoutLabel.truncated || card.detail!==readoutLabel.text)
                        ToolTip.delay:380;ToolTip.text:card.detail
                    }
                }
                Rectangle {
                    id:footer;anchors {left:parent.left;right:parent.right;bottom:parent.bottom;margins:card.border.width}
                    bottomLeftRadius:card.radius-card.border.width;bottomRightRadius:bottomLeftRadius
                    height:44;color:Qt.tint(track.theme.surface,Qt.alpha(track.theme.recessed,.7))
                    Rectangle {width:parent.width;height:1;color:track.theme.line}
                    RowLayout {
                        anchors.fill:parent;anchors.leftMargin:9;anchors.rightMargin:9;spacing:5
                        Repeater {model:["start","stop","reset"]
                            delegate:DisabledTipHost {
                                id:cmdSlot
                                required property string modelData
                                Layout.fillWidth:true; Layout.preferredWidth:1; implicitHeight:29
                                disabled:!cmdBtn.enabled
                                reason:cmdBtn.disabledReason
                                MesCommandButton {
                                    id:cmdBtn
                                    anchors.fill:parent
                                    objectName:"fieldStation_"+card.modelData.id+"_"+command
                                    theme:track.theme; command:cmdSlot.modelData; scopeName:card.stationName
                                    text:track.monitor.workflow.labels[command]; held:card.holds.some(h=>h.command===command)
                                    enabled:!!track?.monitor && !!card && track.monitor.workflow.canIssue(card.modelData,command)
                                        && (command==="stop" || !track.monitor.workflow.pendingGroups)
                                    disabledReason:track?.monitor ? track.monitor.workflow.stationDisabledReason(card.modelData,command) : ""
                                    onActiveFocusChanged:if(activeFocus)track.reveal(card)
                                    onClicked:track.monitor.perform(track.line,card.modelData,command,null,"")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
