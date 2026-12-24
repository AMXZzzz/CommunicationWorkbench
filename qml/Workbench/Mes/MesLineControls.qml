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
    required property var metrics
    readonly property var theme:monitor.theme
    readonly property var workflow:monitor.workflow
    readonly property var clock:monitor.clocks[line.id]
    readonly property var guide:Observations.controlGuide(workflow.catalog,line)
    readonly property bool showGuide:monitor.canConfigure && !!guide
    readonly property bool showTime:Observations.hasStatePoint(line)
    visible:showTime || metrics.length>0 || showGuide
    columns:width>=560?2:1;columnSpacing:10;rowSpacing:6
    Flow {
        id:summary;Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:1;Layout.preferredHeight:implicitHeight;spacing:7
        Rectangle {
            visible:strip.showTime
            width:Math.min(implicitWidth,summary.width);implicitWidth:timeRow.implicitWidth+16;height:28;radius:5;color:strip.theme.recessed;border.color:strip.theme.line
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
            model:strip.metrics
            delegate:Item {
                id:kpi;required property var modelData
                readonly property string value:modelData.source==="constant"?String(modelData.constant??"—"):(strip.monitor.liveValue(modelData.variableKey,modelData.deviceId)||"—")
                width:Math.min(220,summary.width,Math.min(kpiName.implicitWidth,100)+Math.min(kpiValue.implicitWidth,90)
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
    AbstractButton {
        id:config;objectName:"fieldControlGuide";visible:strip.showGuide;hoverEnabled:true
        text:strip.guide?.message||"";Accessible.name:text
        implicitWidth:hint.implicitWidth+30;implicitHeight:30
        Layout.maximumWidth:Math.min(strip.width,225);Layout.alignment:Qt.AlignRight
        background:Rectangle {radius:strip.theme.buttonRadius;color:Qt.alpha(strip.theme.amber,config.hovered ? .13 : .07)
            DashedOutline {anchors.fill:parent;corner:parent.radius;ink:config.visualFocus?strip.theme.ink:strip.theme.amber}}
        contentItem:Item {
            BenchText {id:hint;anchors {left:parent.left;right:arrow.left;leftMargin:7;verticalCenter:parent.verticalCenter}
                theme:strip.theme;font.pixelSize:11;color:strip.theme.amber;text:config.text}
            Glyph {id:arrow;anchors.right:parent.right;anchors.rightMargin:6;anchors.verticalCenter:parent.verticalCenter;name:"right";size:12;color:strip.theme.amber}
        }
        onClicked:strip.monitor.followGuide(strip.guide)
    }
}
