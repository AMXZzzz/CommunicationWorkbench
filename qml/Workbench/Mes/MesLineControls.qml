pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/MesObservations.js" as Observations

GridLayout {
    id:strip
    required property var monitor
    required property var line
    readonly property var theme:monitor.theme
    readonly property var workflow:monitor.workflow
    readonly property var clock:monitor.clocks[line.id]
    readonly property var guide:Observations.controlGuide(workflow.catalog,line)
    readonly property bool showGuide:monitor.canConfigure && !!guide
    readonly property var commands:Object.keys(workflow.labels).filter(key=>(line.stations||[]).some(s=>!!s.bindings?.[key]))
    readonly property var holds:workflow.holds.filter(h=>h.lineId===line.id)
    columns:width>=770?2:1;columnSpacing:10;rowSpacing:6
    Flow {
        id:metrics;Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:1;Layout.preferredHeight:implicitHeight;spacing:7
        Rectangle {
            visible:Observations.hasStatePoint(strip.line)
            width:Math.min(implicitWidth,metrics.width);implicitWidth:timeRow.implicitWidth+16;height:28;radius:5;color:strip.theme.recessed;border.color:strip.theme.line
            Row {
                id:timeRow;anchors.centerIn:parent;spacing:5
                Glyph {anchors.verticalCenter:parent.verticalCenter;name:"clock";size:12;color:strip.theme.muted}
                BenchText {theme:strip.theme;secondary:true;font.pixelSize:11;text:"确认停机"}
                BenchText {theme:strip.theme;code:true;font.bold:true;font.pixelSize:12;text:strip.clock?.sawStop?Observations.duration(strip.clock.stopped):"—"
                    color:strip.clock?.stopped>0?strip.theme.amber:strip.theme.ink}
                Rectangle {anchors.verticalCenter:parent.verticalCenter;width:1;height:11;color:strip.theme.borderStrong}
                BenchText {theme:strip.theme;secondary:true;font.pixelSize:11;text:"未观测"}
                BenchText {theme:strip.theme;code:true;font.bold:true;font.pixelSize:12;text:strip.clock?.sawGap?Observations.duration(strip.clock.unobserved):"—"}
            }
        }
        Repeater {
            model:strip.line.kpis||[]
            delegate:Item {
                id:kpi;required property var modelData
                readonly property string value:modelData.source==="constant"?String(modelData.constant??"—"):(strip.monitor.liveValue(modelData.variableKey,modelData.deviceId)||"—")
                width:Math.min(220,metrics.width,Math.min(kpiName.implicitWidth,100)+Math.min(kpiValue.implicitWidth,90)
                    +Math.min(kpiUnit.implicitWidth,42)+(kpiUnit.visible?8:4));height:28
                Accessible.role:Accessible.StaticText
                Accessible.name:[modelData.name,value,modelData.unit].filter(Boolean).join(" ")
                RowLayout {
                    id:kpiRow;anchors.fill:parent;spacing:4
                    BenchText {id:kpiName;Layout.minimumWidth:0;Layout.maximumWidth:100;theme:strip.theme;secondary:true;font.pixelSize:11;text:kpi.modelData.name}
                    BenchText {id:kpiValue;objectName:"fieldKpi_"+kpi.modelData.id;Layout.fillWidth:true;Layout.minimumWidth:0;theme:strip.theme;text:kpi.value;code:true;font.bold:true;font.pixelSize:13}
                    BenchText {id:kpiUnit;visible:!!text;Layout.maximumWidth:42;theme:strip.theme;secondary:true;font.pixelSize:10;text:kpi.modelData.unit||""}
                }
                HoverHandler{id:kpiHover;blocking:false}
                ToolTip.visible:kpiHover.hovered;ToolTip.delay:450;ToolTip.text:kpi.modelData.name+" · "+kpi.value+" "+(kpi.modelData.unit||"")
            }
        }
    }
    Flow {
        id:actions
        visible:strip.showGuide || strip.commands.length>0
        Layout.fillWidth:strip.columns===1
        Layout.preferredWidth:Math.min(strip.width, (strip.showGuide?config.width:0)+strip.commands.length*82
            +Math.max(0,strip.commands.length-(strip.showGuide?0:1))*spacing)
        Layout.preferredHeight:implicitHeight;Layout.minimumWidth:0;Layout.alignment:Qt.AlignRight;spacing:6
        AbstractButton {
            id:config;objectName:"fieldControlGuide";visible:strip.showGuide;hoverEnabled:true
            text:strip.guide?.message||"";Accessible.name:text
            implicitWidth:hint.implicitWidth+30;width:Math.min(implicitWidth,strip.width,225);height:30
            background:Rectangle {radius:strip.theme.buttonRadius;color:Qt.alpha(strip.theme.amber,config.hovered ? .13 : .07)
                DashedOutline {anchors.fill:parent;corner:parent.radius;ink:config.visualFocus?strip.theme.ink:strip.theme.amber}}
            contentItem:Item {
                BenchText {id:hint;anchors {left:parent.left;right:arrow.left;leftMargin:7;verticalCenter:parent.verticalCenter}
                    theme:strip.theme;font.pixelSize:11;color:strip.theme.amber;text:config.text}
                Glyph {id:arrow;anchors.right:parent.right;anchors.rightMargin:6;anchors.verticalCenter:parent.verticalCenter;name:"right";size:12;color:strip.theme.amber}
            }
            onClicked:strip.monitor.followGuide(strip.guide)
        }
        Repeater {model:strip.commands
            delegate:DisabledTipHost {
                id:lineCmdSlot
                required property string modelData
                width:82; height:30
                disabled:!lineCmdBtn.enabled
                reason:lineCmdBtn.disabledReason
                MesCommandButton {
                    id:lineCmdBtn
                    anchors.fill:parent
                    theme:strip.theme;objectName:"fieldLine_"+command;command:lineCmdSlot.modelData
                    scopeName:strip.line.name;text:"整线"+strip.workflow.labels[command]
                    held:strip.holds.some(h=>h.command===command)
                    enabled:strip.monitor.canOperate && (strip.line.stations||[]).some(s=>strip.workflow.canIssue(s,command))
                        && (command==="stop" || !strip.workflow.pendingGroups)
                    disabledReason:strip.workflow.lineDisabledReason(strip.line,command)
                    onClicked:strip.monitor.perform(strip.line,null,command,null,"")
                }
            }
        }
    }
}
