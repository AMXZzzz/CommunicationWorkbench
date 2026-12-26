pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/BindingCatalog.js" as Bindings
import "../Domain/MesObservations.js" as Observations
import "../../../remote/monitors.js" as Monitors

Flickable {
    id: track
    required property var monitor
    required property var line
    required property var states
    required property var alarmsByStation
    required property var monitorPlan
    readonly property int metricHeight: 27
    readonly property var theme:monitor.theme
    readonly property var stations:line.stations || []
    readonly property int gap:32
    readonly property real columnWidth:{
        const count=Math.max(1,Math.min(4,stations.length))
        return Math.max(234,Math.min(count<4?318:266,Math.floor((width-(count-1)*gap)/count)))
    }
    readonly property var protocolNames:({"modbus-tcp":"Modbus TCP","modbus-rtu":"Modbus RTU","modbus-ascii":"Modbus ASCII",
        "siemens-s7-1200":"S7-1200","siemens-s7-1500":"S7-1500","panasonic-mewtocol":"MEWTOCOL","raw-tcp":"Raw TCP","raw-serial":"Raw Serial"})
    function endpointLabel(device) {
        const endpoint=String(device?.endpoint || "").trim()
        if (!endpoint) return ""
        if (device.transport?.toLowerCase()==="serial" || /^COM\d+\b/i.test(endpoint)) {
            const port=endpoint.split("·")[0].trim()
            return device.station && device.protocol!=="raw-serial" ? port+" · 站 "+device.station : port
        }
        return endpoint
    }
    // Bind the visible text directly so the tooltip follows the same reading as the card.
    component VariableTip: ToolTip {
        id: tip
        required property string summary
        required property var point
        property bool inspect: true
        readonly property string note: String(point?.note ?? "").trim()
        readonly property string action: inspect && point
            ? (track.monitor.frozen ? "查看变量实时详情，监控页保持冻结" : "查看变量详情") : ""
        text: [summary, note ? "备注　" + note : "", action].filter(Boolean).join("\n")
        delay: 380
        padding: 8
        width: Math.min(implicitWidth, 360)
        x: parent ? Math.round((parent.width - width) / 2) : 0
        contentItem: Text {
            text: tip.text
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            lineHeight: 1.16
            font: tip.font
            color: track.theme.ink
        }
        background: Rectangle {
            color: track.theme.elevated
            radius: track.theme.buttonRadius
            border.color: track.theme.borderStrong
        }
    }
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
                readonly property string code:Observations.stationMode(track.monitor.catalog,track.line,modelData,track.monitor.sampleAt,operatingState)
                    || ({run:"运行中",stop:"已停止",alarm:"报警",offline:"离线",unknown:modelData.bindings?.state?"状态未知":"在线"})[operatingState]
                readonly property var commands:Object.keys(track.monitor.workflow.labels).filter(key=>!!modelData.bindings?.[key])
                readonly property string hint:Observations.stationHint(track.monitor.catalog,track.line,modelData,track.monitor.sampleAt)
                readonly property var metrics: {
                    const group = track.monitorPlan.byDevice.get(modelData.deviceId) || []
                    // A single subvalue without KPIs retains its large readout.
                    return group[0]?.kpiIndex === -1 ? [] : group.slice(0, Monitors.stationMonitorLimit)
                }
                readonly property string valueKey:metrics.length ? "" : modelData.valueKey || ""
                readonly property var point:Bindings.point(track.monitor.catalog,valueKey,modelData.deviceId,"read")
                readonly property string reading:valueKey ? track.monitor.liveValue(valueKey,modelData.deviceId) : ""
                readonly property string detail: {
                    const valueInfo = reading !== "" ? [point?.name || point?.address, reading, point?.unit].filter(Boolean).join(" ")
                                    : valueKey && !point ? "主显变量已失效" : ""
                    return [hint, valueInfo].filter(Boolean).join(" · ")
                }
                readonly property var alarms:track.alarmsByStation.get(modelData.id) || []
                readonly property var holds:track.monitor.workflow.holds.filter(h=>h.lineId===track.line.id && h.stationId===modelData.id)
                readonly property bool inView:x+width+track.gap>track.contentX && x<track.contentX+track.width
                readonly property bool alerting:operatingState==="alarm" || alarms.length>0
                readonly property color edgeInk:alerting?(operatingState==="alarm"?track.theme.red:badge.ink):stateInk
                objectName:"fieldStation_"+modelData.id
                width:track.columnWidth
                height:174 + track.monitorPlan.maxRows * track.metricHeight
                radius:10
                color:hover.hovered?track.theme.elevated:track.theme.surface
                border.color:activeFocus?track.theme.accentInk:alerting?Qt.alpha(edgeInk,.78)
                    :hover.hovered?stateInk:track.theme.line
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
                    id:head
                    anchors {left:parent.left;right:parent.right;top:parent.top;margins:card.border.width}
                    height:72; topLeftRadius:card.radius-card.border.width; topRightRadius:topLeftRadius
                    gradient:Gradient {
                        orientation:Gradient.Horizontal
                        GradientStop {position:0;color:Qt.alpha(card.edgeInk,.11)}
                        GradientStop {position:1;color:Qt.alpha(card.edgeInk,0)}
                    }
                    RowLayout {
                        anchors {left:parent.left;right:parent.right;top:parent.top;margins:11}
                        height:25; spacing:7
                        Rectangle {
                            implicitWidth:Math.max(28,numberLabel.implicitWidth+10);implicitHeight:22
                            radius:4;color:track.theme.recessed;border.color:track.theme.line
                            BenchText {id:numberLabel;anchors.centerIn:parent;theme:track.theme;code:true;font.bold:true;text:String(card.index+1).padStart(2,"0")}
                        }
                        BenchText {
                            id:nameLabel;Layout.fillWidth:true;Layout.minimumWidth:0;theme:track.theme
                            text:card.stationName;font.bold:true;font.pixelSize:16
                            fontSizeMode:Text.HorizontalFit;minimumPixelSize:13
                            HoverHandler{id:nameHover;blocking:false}
                            ToolTip.visible:nameLabel.visible && nameHover.hovered && truncated;ToolTip.text:text;ToolTip.delay:400
                        }
                        Rectangle {
                            implicitWidth:statusLabel.implicitWidth+28;implicitHeight:25;radius:6
                            color:Qt.alpha(card.stateInk,.09);border.color:Qt.alpha(card.stateInk,.4)
                            Rectangle {
                                anchors.left:parent.left;anchors.leftMargin:9;anchors.verticalCenter:parent.verticalCenter
                                width:6;height:6;radius:3;color:card.stateInk
                                Rectangle {visible:card.operatingState==="run";anchors.centerIn:parent;width:12;height:12;radius:6;color:Qt.alpha(card.stateInk,.14)}
                            }
                            BenchText {
                                id:statusLabel;objectName:"fieldState_"+card.modelData.id
                                anchors.right:parent.right;anchors.rightMargin:8;anchors.verticalCenter:parent.verticalCenter
                                theme:track.theme;text:card.code;color:card.stateInk;font.bold:true;font.pixelSize:12
                            }
                        }
                    }
                    RowLayout {
                        id:connection
                        anchors {left:parent.left;right:parent.right;bottom:parent.bottom;leftMargin:12;rightMargin:12}
                        height:36;spacing:6
                        Glyph {name:"devices";size:14;color:track.theme.protocolColor(card.device?.protocol||"")}
                        BenchText {
                            objectName:"fieldProtocol_"+card.modelData.id
                            Layout.maximumWidth:connection.width*.47;theme:track.theme;code:true;secondary:true
                            text:track.protocolNames[card.device?.protocol] || card.device?.protocol || "未绑定设备"
                        }
                        BenchText {
                            objectName:"fieldEndpoint_"+card.modelData.id
                            Layout.fillWidth:true;Layout.minimumWidth:0;theme:track.theme;code:true;secondary:true
                            horizontalAlignment:Text.AlignRight;elide:Text.ElideMiddle
                            text:track.endpointLabel(card.device)
                        }
                        HoverHandler{id:deviceHover;blocking:false}
                        ToolTip.visible:connection.visible && deviceHover.hovered && !!card.device
                        ToolTip.delay:400;ToolTip.text:[card.device?.name,card.device?.protocol,card.device?.endpoint].filter(Boolean).join(" · ")
                    }
                    Rectangle {anchors.bottom:parent.bottom;x:12;width:parent.width-24;height:1;color:track.theme.line}
                }
                RowLayout {
                    id:readout
                    anchors {left:parent.left;right:parent.right;top:head.bottom;leftMargin:12;rightMargin:12}
                    height:card.metrics.length ? 35 : footer.y - y
                    spacing:5
                    readonly property bool hasAlarm:card.alarms.length>0
                    readonly property bool hasValue:!hasAlarm && card.operatingState!=="offline" && card.reading!==""
                    Glyph {
                        visible:readout.hasAlarm || card.operatingState==="offline"
                        name:readout.hasAlarm?"alert":"unplug";size:16;color:readout.hasAlarm?badge.ink:track.theme.muted
                    }
                    BenchText {
                        id:readoutLabel;objectName:"fieldReadout_"+card.modelData.id
                        Layout.fillWidth:true;Layout.minimumWidth:0;theme:track.theme;secondary:true;font.pixelSize:13
                        text:readout.hasAlarm ? card.alarms[0].name || "活动报警"
                            : !card.device ? "未绑定设备" : card.operatingState==="offline" ? "设备未连接"
                            : readout.hasValue ? card.point?.name || card.point?.address || "实时读数"
                            : card.hint || (card.metrics.length ? "监控项" : card.valueKey ? (card.point?"暂未取得读数":"主显变量已失效") : "—")
                        font.bold:readout.hasAlarm;color:readout.hasAlarm?badge.ink:track.theme.muted
                        TapHandler {enabled:readout.hasAlarm;cursorShape:Qt.PointingHandCursor;onTapped:badge.activated()}
                        HoverHandler {id:detailHover;blocking:false}
                        VariableTip {
                            objectName:readoutLabel.objectName+"Tip"
                            parent:readoutLabel
                            visible:readoutLabel.visible && detailHover.hovered && text.length>0
                            summary:[badge.details,card.detail].filter(Boolean).join("\n")
                            point:readout.hasValue ? card.point : null
                            inspect:false
                        }
                    }
                    BenchText {
                        visible:card.metrics.length>0 && !readout.hasAlarm
                        theme:track.theme;secondary:true;text:"读数"
                    }
                    BenchText {
                        id:valueLabel;objectName:"fieldValue_"+card.modelData.id
                        visible:readout.hasValue;Layout.maximumWidth:readout.width*.54
                        theme:track.theme;code:true;font.pixelSize:20;font.bold:true;text:readout.hasValue?card.reading:""
                        TapHandler {
                            enabled: !!card.point; cursorShape: Qt.PointingHandCursor
                            onTapped: track.monitor.inspectVariable(card.modelData.deviceId,card.valueKey)
                        }
                        HoverHandler {id:valueHover;blocking:false}
                        font.underline: valueHover.hovered && !!card.point
                        VariableTip {
                            objectName:valueLabel.objectName+"Tip"
                            parent:valueLabel
                            visible:valueLabel.visible && valueHover.hovered
                            summary:card.detail
                            point:card.point
                        }
                    }
                    BenchText {
                        id:unitLabel;visible:readout.hasValue && text!=="";Layout.maximumWidth:readout.width*.18
                        theme:track.theme;secondary:true;text:card.point?.unit||""
                    }
                    StationAlarmBadge {
                        id:badge;objectName:"fieldStationAlarms_"+card.modelData.id
                        theme:track.theme;alarms:card.alarms;animate:card.inView;interactive:true;countOnly:true
                        onActiveFocusChanged:if(activeFocus)track.reveal(card)
                        onActivated:if(alarms.length)track.monitor.showAlarm(alarms[0])
                    }
                }
                Column {
                    id:measurements
                    anchors {left:parent.left;right:parent.right;top:readout.bottom;leftMargin:12;rightMargin:12}
                    Repeater {
                        model:card.metrics
                        delegate:AbstractButton {
                            id:metric
                            objectName:"fieldInspect_"+metric.metricId
                            required property var modelData
                            required property int index
                            readonly property string metricId:modelData.id || card.modelData.id+"_"+index
                            readonly property var point:Bindings.point(track.monitor.catalog,modelData.variableKey,card.modelData.deviceId,"read")
                            readonly property string title:modelData.name || point?.name || "变量已失效"
                            readonly property string value:track.monitor.liveValue(modelData.variableKey,card.modelData.deviceId)
                            readonly property string unit:modelData.unit ?? point?.unit ?? ""
                            width:measurements.width;height:track.metricHeight
                            enabled:!!point
                            hoverEnabled:true
                            Accessible.name:[card.stationName,title,value || "暂无读数",unit,"查看变量详情"].filter(Boolean).join(" ")
                            Accessible.description:metricTip.note
                            onActiveFocusChanged:if(activeFocus)track.reveal(card)
                            onClicked:track.monitor.inspectVariable(card.modelData.deviceId,modelData.variableKey)
                            background:Rectangle {
                                radius:4
                                color:metric.hovered || metric.down ? track.theme.accentSoft : "transparent"
                                border.color:metric.visualFocus ? track.theme.accentInk : "transparent"
                            }
                            Rectangle {width:parent.width;height:1;color:Qt.alpha(track.theme.line,.58)}
                            RowLayout {
                                anchors.fill:parent;spacing:5
                                BenchText {
                                    objectName:"fieldMetricName_"+metric.metricId
                                    Layout.fillWidth:true;Layout.minimumWidth:0
                                    theme:track.theme;font.pixelSize:13
                                    text:Monitors.stationMonitorLabel(metric.title,card.device?.name)
                                }
                                BenchText {
                                    objectName:"fieldKpi_"+metric.metricId
                                    Layout.maximumWidth:measurements.width*.49
                                    theme:track.theme;code:true;font.pixelSize:15;font.bold:true
                                    color:metric.value ? track.theme.accentInk : track.theme.muted
                                    text:metric.value || "—"
                                }
                                BenchText {
                                    visible:!!text;Layout.maximumWidth:measurements.width*.18
                                    theme:track.theme;secondary:true;font.pixelSize:11;text:metric.unit
                                }
                            }
                            HoverHandler {blocking:false;cursorShape:Qt.PointingHandCursor}
                            VariableTip {
                                id:metricTip
                                objectName:metric.objectName+"Tip"
                                parent:metric
                                visible:metric.visible && metric.hovered
                                summary:[metric.title,metric.point?.address,metric.value || "—",metric.unit].filter(Boolean).join("  ")
                                point:metric.point
                            }
                        }
                    }
                }
                Rectangle {
                    id:footer;anchors {left:parent.left;right:parent.right;bottom:parent.bottom;margins:card.border.width}
                    bottomLeftRadius:card.radius-card.border.width;bottomRightRadius:bottomLeftRadius
                    height:54;color:Qt.tint(track.theme.surface,Qt.alpha(track.theme.recessed,.7))
                    Rectangle {width:parent.width;height:1;color:track.theme.line}
                    RowLayout {
                        anchors.fill:parent;anchors.leftMargin:11;anchors.rightMargin:11;spacing:6
                        BenchText {
                            objectName:"fieldMonitorOnly_"+card.modelData.id
                            visible:!card.commands.length;Layout.fillWidth:true;horizontalAlignment:Text.AlignHCenter
                            theme:track.theme;secondary:true;text:"仅监测"
                        }
                        Repeater {model:card.commands
                            delegate:DisabledTipHost {
                                id:cmdSlot
                                required property string modelData
                                Layout.fillWidth:true; Layout.preferredWidth:1; implicitHeight:31
                                disabled:!cmdBtn.enabled
                                reason:cmdBtn.disabledReason
                                MesCommandButton {
                                    id:cmdBtn
                                    anchors.fill:parent
                                    objectName:"fieldStation_"+card.modelData.id+"_"+command
                                    theme:track.theme; command:cmdSlot.modelData; scopeName:card.stationName
                                    text:track.monitor.workflow.labels[command]; held:card.holds.some(h=>h.command===command)
                                    enabled:!!track?.monitor && track.monitor.canOperate && !!card && track.monitor.workflow.canIssue(card.modelData,command)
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
