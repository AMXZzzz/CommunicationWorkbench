pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/MesObservations.js" as Observations
import "../Domain/BindingCatalog.js" as Bindings

ColumnLayout {
    id:strip
    required property var monitor
    required property var line
    required property var metrics
    required property bool hasParameters
    readonly property var theme:monitor.theme
    readonly property var workflow:monitor.workflow
    readonly property var guide:Observations.controlGuide(workflow.catalog,line)
    readonly property bool showGuide:monitor.canConfigure && !!guide
    visible:metrics.length>0 || hasParameters || showGuide
    spacing:4
    Flow {
        id:summary;objectName:"fieldLineMetrics_"+strip.line.id
        Layout.fillWidth:true;Layout.minimumWidth:0;Layout.preferredWidth:1;Layout.preferredHeight:implicitHeight;spacing:7
        visible:strip.metrics.length>0
        Repeater {
            model:strip.metrics
            delegate:Item {
                id:kpi;required property var modelData
                readonly property var point:modelData.source==="constant"?null:Bindings.point(strip.monitor.catalog,modelData.variableKey,modelData.deviceId,"read")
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
                TapHandler {
                    enabled:!!kpi.point;cursorShape:Qt.PointingHandCursor
                    onTapped:strip.monitor.inspectVariable(kpi.modelData.deviceId,kpi.modelData.variableKey)
                }
                VariableTooltip {
                    parent:kpi;visible:kpi.visible && kpiHover.hovered
                    theme:strip.theme;frozen:!!strip.monitor.frozen
                    point:kpi.point;heading:kpiName.text;readingText:kpi.value;unitText:kpiUnit.text
                }
            }
        }
    }
    RowLayout {
        visible:strip.hasParameters || strip.showGuide
        // A change in connection status must not move the input or send button.
        Layout.fillWidth:true;Layout.minimumHeight:28;spacing:10
        BenchText {visible:strip.hasParameters;theme:strip.theme;text:"整线参数下发";font.bold:true}
        Rectangle {Layout.fillWidth:true;implicitHeight:1;color:strip.hasParameters?strip.theme.line:"transparent"}
        AbstractButton {
            id:config;objectName:"fieldControlGuide";visible:strip.showGuide;hoverEnabled:true
            text:strip.guide?.message||"";Accessible.name:text
            implicitWidth:hint.implicitWidth+30;implicitHeight:28
            Layout.maximumWidth:225;Layout.minimumWidth:0
            ToolTip.visible:hovered && hint.truncated;ToolTip.text:text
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
}
