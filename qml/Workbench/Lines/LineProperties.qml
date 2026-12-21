pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Mes
import QtQuick.Layouts

Rectangle{
    id:pane
    required property var page
    readonly property var theme:page.theme
    readonly property var st:page.station
    readonly property var ln:page.active
    readonly property int boundCount:st?page.schema.bindingStates(st).filter(s=>s==="bound").length:0
    readonly property var stateStations:ln.stations.filter(s=>!!s.bindings?.state)
    readonly property int inheritedCount:stateStations.filter(s=>s.useLineMapping!==false).length
    readonly property bool showMapping:st?!!st.bindings.state:!!ln.stateKey || inheritedCount>0
    readonly property string aggregateLabel:stateStations.length?"由 "+stateStations.length+" 个工站汇总":"不采集"
    readonly property bool narrow:width<650
    Layout.fillWidth:true;implicitHeight:body.implicitHeight+24
    radius:7;color:theme.surface;border.color:Qt.alpha(theme.accent,.44)
    Rectangle{x:1;y:1;width:parent.width-2;height:44;radius:6;color:Qt.tint(pane.theme.surface,Qt.alpha(pane.theme.accent,.15))}
    Rectangle{x:0;y:6;width:3;height:parent.height-12;radius:1;color:pane.theme.accent}
    component Txt:Text{font.family:pane.theme.font;font.pixelSize:13;color:pane.theme.muted;verticalAlignment:Text.AlignVCenter}
    component Head:Txt{font.weight:Font.DemiBold;color:pane.theme.ink}
    component Field:VarInput{theme:pane.theme;Layout.fillWidth:true;Layout.minimumWidth:40}
    component Pick:LineChoice{theme:pane.theme;Layout.fillWidth:true;Layout.minimumWidth:60}
    component Btn:VarAction{theme:pane.theme}
    component Divider:Rectangle{Layout.fillWidth:true;implicitHeight:1;color:pane.theme.line}
    function options(write){return st?.deviceId?page.schema.variableOptions(st.deviceId,write?"write":"read"):[]}
    function focusParameters(){addParameter.forceActiveFocus(Qt.ShortcutFocusReason)}
    function openPoint(role) {
        for (let i = 0; i < pointRows.count; ++i) {
            const row = pointRows.itemAt(i)
            if (row && row.key === role) {
                row.editor.forceActiveFocus(Qt.ShortcutFocusReason)
                row.editor.popup.open()
                return
            }
        }
    }
    ColumnLayout{
        id:body;x:14;y:5;width:parent.width-28;spacing:10
        RowLayout{
            Layout.fillWidth:true;Layout.preferredHeight:34;spacing:7
            Rectangle{implicitWidth:7;implicitHeight:7;radius:4;color:pane.theme.accent}
            Head{Layout.fillWidth:true;Layout.minimumWidth:0;elide:Text.ElideRight;text:pane.st?"工站属性 · "+pane.page.schema.stationName(pane.st):"整线属性 · "+pane.ln.name;font.pixelSize:15}
            Txt{text:pane.st?(pane.boundCount?"已绑定 "+pane.boundCount+" 项":"按需绑定"):"按需配置";color:pane.theme.accentInk}
        }
        Divider{}
        GridLayout{
            Layout.fillWidth:true;columns:2;columnSpacing:8;rowSpacing:7
            Txt{visible:!!pane.st;text:"工站显示名"}Field{visible:!!pane.st;objectName:"lineStationFieldname";text:pane.st?.followDeviceName?"":pane.st?.name||""
                placeholderText:pane.page.schema.stationName(pane.st)||"跟随设备管理";onTextEdited:pane.page.alterOwner(o=>{o.followDeviceName=!text.trim();o.name=text.trim()||pane.page.schema.deviceName(o.deviceId)})}
            Txt{text:pane.st?"绑定设备":"线主控设备"}
            Pick{
                objectName:"lineDevicePick";options:pane.page.schema.deviceOptions().filter(d=>!pane.st || pane.page.schema.availableDevices(pane.ln,pane.st.deviceId,"stations",pane.st.id).some(v=>d.key===v.id));chosen:(pane.st?pane.st.deviceId:pane.ln.masterDeviceId)||""
                placeholder:pane.st?"— 未选择 —":"— 不绑定 —"
                onPicked:key=>pane.page.changeDevice(key)
            }
            Txt{visible:!pane.st;text:"整线状态"}
            Pick{
                id:stateSource;objectName:"lineStatePoint";visible:!pane.st && (!!pane.ln.masterDeviceId || !!chosen)
                options:pane.page.schema.variableOptions(pane.ln.masterDeviceId,"read");chosen:pane.ln.stateKey||""
                placeholder:pane.aggregateLabel;onPicked:key=>pane.page.alter(l=>l.stateKey=key)
            }
            Txt{
                objectName:"lineAggregateHint";visible:!pane.st && !pane.ln.masterDeviceId && !pane.ln.stateKey
                Layout.fillWidth:true;Layout.minimumWidth:0;wrapMode:Text.Wrap
                text:pane.stateStations.length?pane.aggregateLabel:"不采集 · 可按需绑定线主控或工站状态点位"
            }
        }
        RowLayout{
            visible:!!pane.st;Layout.fillWidth:true
            Head{Layout.fillWidth:true;text:"控制与状态点位（可选）"}
            Txt{text:"整线下发时跳过未绑定的动作"}
        }
        Repeater{
            id:pointRows
            model:pane.st?pane.page.schema.stationRoles.length:0
            RowLayout{
                id:point;required property int index
                readonly property string key:pane.page.schema.stationRoles[index]
                property alias editor:pointEditor
                readonly property string caption:["状态","启动","停止","复位"][index]
                readonly property var cmd:pane.st?.commands?.[key]||{}
                readonly property bool hasCommand:key!=="state" && !!pointEditor.chosen
                readonly property bool pulse:hasCommand && cmd.mode==="pulse"
                Layout.fillWidth:true;spacing:5
                Txt{Layout.preferredWidth:35;text:point.caption}
                Pick{id:pointEditor;objectName:"stationPoint"+point.key;placeholder:"— 不绑定 —";options:pane.options(point.key!=="state");chosen:pane.st?.bindings?.[point.key]||"";onPicked:key=>pane.page.alterOwner(o=>o.bindings[point.key]=key)}
                Txt{visible:point.key==="state" && !!pointEditor.chosen;text:"只读"}
                Field{
                    visible:point.hasCommand;Layout.fillWidth:false;Layout.preferredWidth:45;text:String(point.cmd.value??"1")
                    objectName:"lineCommandValue"+point.key
                    Accessible.name:point.caption+"写入值";onTextEdited:pane.page.alterOwner(o=>o.commands[point.key].value=text)
                }
                Btn{visible:point.hasCommand;text:point.pulse?"脉冲":"保持";Accessible.description:"脉冲写入后回零";onClicked:pane.page.alterOwner(o=>o.commands[point.key].mode=point.pulse?"hold":"pulse")}
                Field{visible:point.pulse;Layout.fillWidth:false;Layout.preferredWidth:58;text:String(point.cmd.pulseMs??300);validator:IntValidator{bottom:1;top:60000} Accessible.name:"脉冲毫秒";onTextEdited:if(acceptableInput)pane.page.alterOwner(o=>o.commands[point.key].pulseMs=Number(text))}
                Txt{visible:point.pulse;text:"ms"}
            }
        }
        Divider{visible:!!pane.st || pane.showMapping}
        RowLayout{
            objectName:"stateMappingHeader";visible:pane.showMapping;Layout.fillWidth:true
            Head{Layout.fillWidth:true;text:pane.st?"状态映射":"默认状态映射"}
            Txt{visible:!pane.st;font.pixelSize:12
                text:pane.inheritedCount?(pane.ln.stateKey?"线主控和 ":"")+pane.inheritedCount+" 个工站使用":"线主控使用"}
            Btn{visible:!!pane.st;text:pane.st?.useLineMapping?"继承整线 · 单独覆盖":"独立映射 · 改为继承";onClicked:pane.page.alterOwner(o=>{if(o.useLineMapping)o.mapping=pane.ln.mapping.slice();o.useLineMapping=!o.useLineMapping})}
        }
        RowLayout{
            visible:pane.showMapping;Layout.fillWidth:true;spacing:14
            Repeater{
                model:["运行","停止","报警"]
                RowLayout{
                    id:map;required property int index;required property string modelData;spacing:7
                    Layout.fillWidth:true;Layout.preferredWidth:1
                    Txt{text:map.modelData;color:[pane.theme.okInk,pane.theme.amber,pane.theme.red][map.index]}
                    Field{
                        objectName:"stateMappingValue"+map.index;Accessible.name:map.modelData+"对应值"
                        readOnly:!!pane.st&&pane.st.useLineMapping
                        text:String((pane.st&&!pane.st.useLineMapping?pane.st.mapping:pane.ln.mapping)?.[map.index]??"")
                        onTextEdited:pane.page.alterOwner(o=>o.mapping[map.index]=text)
                    }
                }
            }
        }
        RowLayout{
            visible:!!pane.st;Layout.fillWidth:true
            Txt{text:"卡片副值"}
            Pick{options:pane.options(false);chosen:pane.st?.valueKey||"";placeholder:"— 不显示 —";onPicked:key=>pane.page.alterOwner(o=>o.valueKey=key)}
        }
        Repeater{
            model:pane.st?pane.ln.params:[];delegate:RowLayout{
                id:binding;required property var modelData;Layout.fillWidth:true
                Txt{text:binding.modelData.name+" · 写入变量"}
                Pick{objectName:"stationParamPoint"+binding.modelData.id;options:pane.options(true);chosen:pane.st?.paramBindings?.[binding.modelData.id]||""
                    onPicked:key=>pane.page.alterOwner(s=>{s.paramBindings=Object.assign({},s.paramBindings);s.paramBindings[binding.modelData.id]=key})}
            }
        }
        Divider{visible:!pane.st}
        RowLayout{
            visible:!pane.st;Layout.fillWidth:true;spacing:9
            Head{text:"整线参数"}
            Txt{Layout.fillWidth:true;font.pixelSize:12;text:pane.ln.params.length?pane.ln.params.length+" 项 · 统一下发":"统一下发"}
            Btn{id:addParameter;objectName:"lineParamAdd";implicitHeight:30;pad:9;text:"＋ 添加参数";onClicked:pane.page.alter(l=>l.params.push(pane.page.schema.parameter()))}
        }
        Repeater{
            model:pane.st?0:pane.ln.params.length
            ColumnLayout{
                id:param;required property int index
                readonly property var dataRow:pane.ln.params[index]||{}
                Layout.fillWidth:true;spacing:4
                RowLayout{
                    Layout.fillWidth:true;spacing:5
                    Field{text:param.dataRow.name||"";placeholderText:"参数名";Accessible.name:"参数名";onTextEdited:pane.page.alter(l=>l.params[param.index].name=text)}
                    Field{Layout.fillWidth:false;Layout.preferredWidth:57;text:param.dataRow.unit||"";placeholderText:"单位";Accessible.name:"单位";onTextEdited:pane.page.alter(l=>l.params[param.index].unit=text)}
                    Field{Layout.fillWidth:false;Layout.preferredWidth:43;text:String(param.dataRow.precision??0);validator:IntValidator{bottom:0;top:9} Accessible.name:"回显小数位";onTextEdited:if(acceptableInput)pane.page.alter(l=>l.params[param.index].precision=Number(text))}
                    Txt{text:"位小数"}
                    Btn{text:"删除";danger:true;onClicked:pane.page.alter(l=>{const removed=l.params.splice(param.index,1)[0];for(const s of l.stations)if(s.paramBindings)delete s.paramBindings[removed.id]})}
                }
                RowLayout{
                    visible:!!pane.ln.masterDeviceId || !!param.dataRow.variableKey
                    Layout.fillWidth:true;Txt{text:"线主控写入（可选）"}
                    Pick{objectName:"lineParamPoint"+param.index;placeholder:"— 不绑定 —";options:pane.page.schema.variableOptions(pane.ln.masterDeviceId,"write");chosen:param.dataRow.variableKey||"";onPicked:key=>pane.page.alter(l=>l.params[param.index].variableKey=key)}
                }
            }
        }
        Divider{visible:!pane.st}
        LineKpis {visible:!pane.st;Layout.fillWidth:true;page:pane.page}
    }
}
