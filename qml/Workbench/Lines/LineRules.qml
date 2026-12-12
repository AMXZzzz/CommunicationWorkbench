pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Mes
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/MonitorValues.js" as Values

Rectangle {
    id:pane
    required property var page
    readonly property var theme:page.theme
    readonly property var owner:page.station || page.active
    readonly property var rules:owner.rules || []
    readonly property bool narrow:width<390
    implicitHeight:body.implicitHeight+24
    color:theme.surface;border.color:Qt.alpha(theme.red,.45);radius:7
    Rectangle{x:1;y:1;width:parent.width-2;height:44;radius:6;color:Qt.tint(pane.theme.surface,Qt.alpha(pane.theme.red,.15))}
    Rectangle{x:0;y:6;width:3;height:parent.height-12;radius:1;color:pane.theme.red}
    component Caption: Text {font.family:pane.theme.font;font.pixelSize:13;color:pane.theme.muted;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight}
    component Field: VarInput {theme:pane.theme;Layout.fillWidth:true;Layout.minimumWidth:60}
    component Pick: LineChoice {theme:pane.theme;Layout.fillWidth:true;Layout.minimumWidth:80}
    function setRule(index,key,value){page.alterOwner(o=>o.rules[index][key]=value)}
    ColumnLayout{
        id:body;x:13;y:5;width:parent.width-26;spacing:12
        RowLayout{
            Layout.fillWidth:true;Layout.preferredHeight:34;spacing:7
            Glyph{name:"alert";size:18;color:pane.theme.red}
            Caption{Layout.fillWidth:true;Layout.minimumWidth:0;text:pane.page.station?"工站报警规则":"产线报警规则";color:pane.theme.ink;font.pixelSize:15;font.weight:Font.DemiBold}
            Caption{text:pane.rules.length+" 条规则";color:pane.theme.red}
            VarAction{objectName:"lineRuleAdd";theme:pane.theme;text:"＋ 新建规则";textInk:pane.theme.red;onClicked:pane.page.alterOwner(o=>o.rules.push(pane.page.schema.rule()))}
        }
        Caption{Layout.fillWidth:true;wrapMode:Text.Wrap;text:"触发变量满足设定条件时生成报警。"}
        Repeater{
            model:pane.rules.length
            Rectangle{
                id:rr;required property int index
                readonly property var r:pane.rules[index]||{}
                readonly property color shade:r.severity==="alarm"?pane.theme.red:r.severity==="warning"?pane.theme.amber:pane.theme.accentInk
                Layout.fillWidth:true;implicitHeight:ruleBox.implicitHeight+18;radius:5;color:pane.theme.recessed;border.color:Qt.alpha(shade,.36)
                ColumnLayout{
                    id:ruleBox; x:9;y:9;width:parent.width-18;spacing:7
                    RowLayout{
                        Layout.fillWidth:true
                        Rectangle{
                            implicitWidth:42;implicitHeight:21;radius:4;color:Qt.alpha(rr.shade,.14);border.color:Qt.alpha(rr.shade,.45)
                            Caption{anchors.centerIn:parent;text:rr.r.severity==="alarm"?"报警":rr.r.severity==="warning"?"预警":"提示";font.pixelSize:12;color:rr.shade}
                        }
                        Caption{Layout.fillWidth:true;text:rr.r.name||("规则 "+(rr.index+1));font.weight:Font.DemiBold;color:pane.theme.ink}
                        VarAction{theme:pane.theme;text:"删除规则";danger:true;onClicked:pane.page.alterOwner(o=>o.rules.splice(rr.index,1))}
                    }
                    GridLayout{
                        Layout.fillWidth:true;columns:pane.narrow?2:4;rowSpacing:6;columnSpacing:8
                        Caption{text:"名称"}Field{objectName:"ruleName"+rr.index;text:rr.r.name||"";onTextEdited:pane.setRule(rr.index,"name",text)}
                        Caption{text:"编码"}Field{text:rr.r.code||"";onTextEdited:pane.setRule(rr.index,"code",text)}
                        Caption{text:"严重度"}Pick{options:pane.page.schema.options([["alarm","报警"],["warning","预警"],["info","提示"]]);optional:false;chosen:rr.r.severity||"alarm";onPicked:key=>pane.setRule(rr.index,"severity",key)}
                        Caption{text:"触发变量"}Pick{objectName:"lineRulePoint"+rr.index;placeholder:"选择触发变量";Accessible.name:"报警触发变量";options:pane.page.schema.variableOptions(pane.page.station?pane.page.station.deviceId:pane.page.active.masterDeviceId,"read");chosen:rr.r.variableKey||""
                            onPicked:key=>pane.page.alterOwner(o=>{const r=o.rules[rr.index],ops=Values.options(pane.page.schema.variable(key)?.kind);r.variableKey=key;if(!ops.some(x=>x.key===r.op))r.op=ops[0].key})}
                        Caption{text:"比较"}Pick{options:Values.options(pane.page.schema.variable(rr.r.variableKey)?.kind);optional:false;chosen:rr.r.op||"==";onPicked:key=>pane.setRule(rr.index,"op",key)}
                        Caption{visible:rr.r.op!=="on"&&rr.r.op!=="off";text:rr.r.op?.startsWith("bit")?"位号 (0–63)":"阈值"}
                        Field{visible:rr.r.op!=="on"&&rr.r.op!=="off";text:String(rr.r.threshold??"");onTextEdited:pane.setRule(rr.index,"threshold",text)}
                    }
                    RowLayout{
                        Layout.fillWidth:true;Caption{text:"处置建议"}Field{text:rr.r.advice||"";onTextEdited:pane.setRule(rr.index,"advice",text)}
                    }
                }
            }
        }
    }
}
