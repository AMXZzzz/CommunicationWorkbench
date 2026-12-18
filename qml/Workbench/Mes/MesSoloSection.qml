pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/BindingCatalog.js" as Bindings
import "../Domain/MesObservations.js" as Observations

ColumnLayout {
    id: section
    required property var monitor
    required property var line
    readonly property var theme:monitor.theme
    readonly property var solos:line.solos || []
    readonly property bool expanded:monitor.solosVisible(line.id)
    spacing:8
    RowLayout {
        Layout.fillWidth:true
        ShellButton {id:toggle;objectName:"fieldSoloSection";theme:section.theme;text:"离散设备 · "+section.solos.length
            glyph:section.expanded?"down":"right";onClicked:section.monitor.toggleSolos(section.line.id)}
        Item {Layout.fillWidth:true}
        ShellButton {objectName:"fieldAddSolo";theme:section.theme;glyph:"plus";text:"添加离散设备"
            visible:section.monitor.canConfigure;onClicked:section.monitor.openSolo(section.line.id,"",null)}
    }
    CollapsibleSection {
        objectName:"fieldSoloReveal_"+section.line.id; Layout.fillWidth:true
        theme:section.theme; expanded:section.expanded; contentExtent:section.solos.length?cards.implicitHeight:empty.implicitHeight
        Rectangle {
            id:empty; visible:!section.solos.length; width:parent.width; height:implicitHeight
            implicitHeight:Math.max(40,message.implicitHeight+16); color:"transparent";radius:section.theme.buttonRadius
            DashedOutline {anchors.fill:parent;ink:section.theme.borderStrong;corner:parent.radius}
            BenchText {id:message;anchors.verticalCenter:parent.verticalCenter;x:12;width:Math.max(0,parent.width-24)
                theme:section.theme;secondary:true;wrapMode:Text.Wrap;text:"此产线还没有离散设备。可从设备管理中选择设备并添加监控变量。"}
        }
        Flow {
            id:cards;visible:section.solos.length>0;width:parent.width;spacing:10
            readonly property real cardWidth:Math.min(278,width)
            readonly property int columns:cardWidth>=216?2:1
            readonly property int rowHeight:36
            readonly property int visibleRows:Math.min(Math.ceil(6/columns),
                section.solos.reduce((rows,solo)=>Math.max(rows,Math.ceil((solo.metrics||[]).length/columns)),1))
            Repeater {
                model:section.solos
                delegate:Rectangle {
                    id:card
                    required property var modelData
                    required property int index
                    readonly property var device:section.monitor.catalog.byDevice[modelData.deviceId]
                    readonly property string title:modelData.name || device?.name || "未绑定设备"
                    readonly property string address:device?[device.protocol,device.endpoint,
                        device.station!=null && /^(modbus|panasonic)/.test(device.protocol)?"站 "+device.station:""].filter(Boolean).join(" · "):"设备已从设备管理中移除"
                    readonly property var metrics:modelData.metrics || []
                    readonly property var points:metrics.map(m=>Bindings.point(section.monitor.catalog,m.variableKey,modelData.deviceId,"read"))
                    readonly property var polled:points.filter(p=>p?.poll)
                    readonly property bool stale:polled.some(p=>p.error || p.stale || p.awaitingRead || !Observations.freshReading(p,section.monitor.sampleAt))
                    readonly property string periodLabel:{
                        if(!device)return "绑定失效"
                        if(!device.online)return "离线"
                        if(!metrics.length)return "无指标"
                        if(points.some(p=>!p))return "绑定失效"
                        if(!polled.length)return "未轮询"
                        if(stale)return "未更新"
                        if(polled.length<metrics.length)return "部分轮询"
                        const periods=polled.map(p=>p.period || 200)
                        const min=Math.min(...periods),max=Math.max(...periods)
                        return (min===max?String(min):min+"–"+max)+" ms"
                    }
                    objectName:"fieldSoloCard"+index
                    width:cards.cardWidth;height:75+cards.visibleRows*cards.rowHeight;radius:section.theme.panelRadius
                    color:section.theme.surface;border.color:cardHover.hovered?section.theme.borderStrong:section.theme.line
                    HoverHandler {id:cardHover;blocking:false}
                    ColumnLayout {
                        anchors.fill:parent;anchors.margins:9;spacing:3
                        RowLayout {
                            Layout.fillWidth:true;spacing:5
                            Rectangle {implicitWidth:7;implicitHeight:7;radius:4;color:!card.device?.online?section.theme.dim:card.stale?section.theme.amber:section.theme.okInk}
                            BenchText {objectName:"fieldSoloName"+card.index;Layout.fillWidth:true;Layout.minimumWidth:0
                                theme:section.theme;text:card.title;font.bold:true
                                HoverHandler{id:nameHover;blocking:false}
                                ToolTip.visible:nameHover.hovered && truncated;ToolTip.delay:350;ToolTip.text:text}
                            Rectangle {
                                implicitWidth:period.implicitWidth+12; implicitHeight:19; radius:9; color:section.theme.recessed; border.color:section.theme.line
                                BenchText {id:period;objectName:"fieldSoloPeriod"+card.index;anchors.centerIn:parent;theme:section.theme
                                    code:true;font.pixelSize:10;text:card.periodLabel;color:section.theme.muted}
                            }
                            ShellButton {objectName:"fieldEditSolo"+card.index;implicitHeight:25;theme:section.theme;text:"编辑"
                                visible:section.monitor.canConfigure;onClicked:section.monitor.openSolo(section.line.id,card.modelData.id || ("legacy-solo:"+section.line.id+":"+card.index),card.modelData)}
                        }
                        BenchText {
                            objectName:"fieldSoloAddress"+card.index;Layout.fillWidth:true;Layout.minimumWidth:0;theme:section.theme;secondary:true;code:true;text:card.address
                            HoverHandler{id:addressHover;blocking:false}
                            ToolTip.visible:addressHover.hovered && truncated;ToolTip.delay:350;ToolTip.text:text
                        }
                        Rectangle {Layout.fillWidth:true;implicitHeight:1;color:section.theme.line}
                        Flickable {
                            id:view;objectName:"fieldSoloMetrics"+card.index;Layout.fillWidth:true;Layout.fillHeight:true
                            clip:true;contentWidth:width;contentHeight:grid.implicitHeight;interactive:contentHeight>height+1
                            boundsBehavior:Flickable.StopAtBounds
                            ScrollBar.vertical:ScrollBar {policy:view.interactive?ScrollBar.AsNeeded:ScrollBar.AlwaysOff}
                            Grid {
                                id:grid;columns:cards.columns;columnSpacing:6;width:Math.max(0,view.width-(view.interactive?10:0))
                                Repeater {
                                    model:card.metrics
                                    delegate:Item {
                                        id:metric; required property var modelData
                                        readonly property var point:Bindings.point(section.monitor.catalog,modelData.variableKey,card.modelData.deviceId,"read")
                                        readonly property string value:section.monitor.liveValue(modelData.variableKey,card.modelData.deviceId)
                                        readonly property string unit:modelData.unit ?? point?.unit ?? ""
                                        width:Math.max(0,(grid.width-(grid.columns-1)*grid.columnSpacing)/grid.columns);height:cards.rowHeight
                                        Column {
                                            width:parent.width;anchors.verticalCenter:parent.verticalCenter
                                            BenchText {id:keyLabel;width:parent.width;theme:section.theme;secondary:true;font.pixelSize:11
                                                text:metric.point?(metric.modelData.label||metric.point.name):"变量已失效"}
                                            RowLayout {
                                                width:parent.width;spacing:3
                                                BenchText {id:valLabel;Layout.maximumWidth:Math.max(0,metric.width-Math.min(unitLabel.implicitWidth,metric.width*.42)-3);theme:section.theme;code:true;font.bold:true
                                                    text:metric.value===""?"—":metric.value}
                                                BenchText {id:unitLabel;Layout.maximumWidth:metric.width*.42;theme:section.theme;secondary:true;font.pixelSize:10;text:metric.unit}
                                                Item {Layout.fillWidth:true}
                                            }
                                        }
                                        HoverHandler{id:metricHover;blocking:false}
                                        ToolTip.visible:metricHover.hovered && (keyLabel.truncated || valLabel.truncated || unitLabel.truncated);ToolTip.delay:380
                                        ToolTip.text:keyLabel.text+" · "+valLabel.text+" "+unitLabel.text
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
