pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import QtQuick.Layouts

ColumnLayout {
    id:pane
    required property var page
    readonly property var theme:page.theme
    readonly property var st:page.station
    readonly property var ln:page.active
    readonly property var monitors:page.monitorPlan.byDevice.get(st?.deviceId) || []
    readonly property var monitorChoices:options(false).filter(o=>!monitors.some(m=>m.variableKey===o.key))
    readonly property int boundCount:st?page.schema.bindingStates(st).filter(s=>s==="bound").length:0
    readonly property var stateStations:ln.stations.filter(s=>!!s.bindings?.state)
    readonly property int inheritedCount:stateStations.filter(s=>s.useLineMapping!==false).length
    readonly property bool showMapping:st?!!st.bindings.state:!!ln.stateKey || inheritedCount>0
    readonly property var stateCodes:(st && !st.useLineMapping?st.mapping:ln.mapping) || []
    readonly property string aggregateLabel:stateStations.length?"由 "+stateStations.length+" 个工站汇总":"不采集"
    readonly property bool paired: !st && showMapping && width >= 760
    spacing: 14

    component Section: LineSection { theme: pane.theme }
    component Txt:Text{textFormat:Text.PlainText;font.family:pane.theme.font;font.pixelSize:13;color:pane.theme.muted;verticalAlignment:Text.AlignVCenter}
    component Head:Txt{font.pixelSize:14;font.weight:Font.DemiBold;color:pane.theme.ink}
    component Field:VarInput{theme:pane.theme;Layout.fillWidth:true;Layout.minimumWidth:40}
    component Pick:LineChoice{theme:pane.theme;Layout.fillWidth:true;Layout.minimumWidth:60}
    component Btn:VarAction{theme:pane.theme}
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

    GridLayout {
        Layout.fillWidth: true
        columns: pane.paired ? 2 : 1
        columnSpacing: pane.spacing
        rowSpacing: pane.spacing
        uniformCellWidths: true

        Section {
            objectName: "lineBasicsSection"
            Layout.fillHeight: true
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                Glyph { name: pane.st ? "devices" : "topology"; size: 17; color: pane.theme.accentInk }
                Head{Layout.fillWidth:true;Layout.minimumWidth:0;elide:Text.ElideRight;text:pane.st?"工站属性 · "+pane.page.schema.stationName(pane.st):"整线属性 · "+pane.ln.name;font.pixelSize:15}
                Txt {
                    visible: !!pane.st
                    text: pane.boundCount ? "已绑定 "+pane.boundCount+" 项" : "按需绑定"
                    color: pane.theme.accentInk
                }
            }
            GridLayout{
                Layout.fillWidth:true;columns:2;columnSpacing:12;rowSpacing:10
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
                Head{Layout.fillWidth:true;text:"控制与状态点位（可选）";font.pixelSize:13}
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
        }

        Section {
            objectName: "stateMappingSection"
            visible: pane.showMapping
            Layout.fillHeight: true
            RowLayout {
                objectName: "stateMappingHeader"
                Layout.fillWidth: true
                spacing: 8
                Glyph { name: "layers"; size: 17; color: pane.theme.accentInk }
                Head{Layout.fillWidth:true;text:pane.st?"状态映射":"默认状态映射"}
                Txt{visible:!pane.st;font.pixelSize:12
                    text:pane.inheritedCount?(pane.ln.stateKey?"线主控和 ":"")+pane.inheritedCount+" 个工站使用":"线主控使用"}
                Btn{visible:!!pane.st;text:pane.st?.useLineMapping?"继承整线 · 单独覆盖":"独立映射 · 改为继承";onClicked:pane.page.alterOwner(o=>{if(o.useLineMapping)o.mapping=pane.ln.mapping.slice();o.useLineMapping=!o.useLineMapping})}
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 14
                Repeater {
                    model: pane.stateCodes.length>3?["自动","待机","报警"]:["运行","停止","报警"]
                    GridLayout {
                        id: map
                        required property int index
                        required property string modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        columns: pane.paired ? 1 : 2
                        columnSpacing: 8
                        rowSpacing: 8
                        Txt{text:map.modelData;color:[pane.theme.okInk,pane.theme.amber,pane.theme.red][map.index]}
                        Field{
                            objectName:"stateMappingValue"+map.index;Accessible.name:map.modelData+"对应值"
                            readOnly:!!pane.st&&pane.st.useLineMapping
                            text:String(pane.stateCodes[map.index]??"")
                            onTextEdited:pane.page.alterOwner(o=>o.mapping[map.index]=text)
                        }
                    }
                }
            }
            RowLayout {
                Layout.fillWidth:true
                visible:pane.stateCodes.length>3 || !pane.st || !pane.st.useLineMapping
                Repeater {
                    model:pane.stateCodes.length>3?["手动","老化"]:[]
                    RowLayout {
                        id:extra
                        required property int index
                        required property string modelData
                        Layout.fillWidth:true
                        Txt {text:extra.modelData}
                        Field {
                            objectName:"stateMappingValue"+(extra.index+3)
                            Accessible.name:extra.modelData+"对应值"
                            readOnly:!!pane.st && pane.st.useLineMapping
                            text:String(pane.stateCodes[extra.index+3]??"")
                            onTextEdited:pane.page.alterOwner(o=>o.mapping[extra.index+3]=text)
                        }
                    }
                }
                Btn {
                    visible:!pane.st || !pane.st.useLineMapping
                    text:pane.stateCodes.length>3?"移除扩展状态":"＋ 手动 / 老化"
                    onClicked:pane.page.alterOwner(o=>o.mapping=o.mapping.length>3?o.mapping.slice(0,3):o.mapping.concat(["",""]))
                }
            }
        }
    }

    Section {
        objectName:"stationMonitorsSection"
        visible: !!pane.st
        RowLayout{
            Layout.fillWidth:true;spacing:8
            Glyph {name:"monitor";size:17;color:pane.theme.accentInk}
            Head{Layout.fillWidth:true;text:"卡片监控"}
            Txt{
                objectName:"stationMonitorCount"
                text:pane.monitors.length+" / "+pane.page.monitorLimit
                color:pane.monitors.length>pane.page.monitorLimit ? pane.theme.amber : pane.theme.accentInk
            }
        }
        Repeater {
            model:pane.monitors.length
            RowLayout {
                id:monitor
                required property int index
                readonly property var entry:pane.monitors[index] || ({})
                readonly property var point:pane.page.schema.variable(entry.variableKey)
                Layout.fillWidth:true;spacing:6
                Field {
                    objectName:"stationMonitorName"+monitor.index; Accessible.name:"监控名称"
                    Layout.fillWidth:false;Layout.preferredWidth:120
                    text:monitor.entry.name ?? monitor.point?.name ?? ""
                    placeholderText:"名称";onTextEdited:pane.page.editMonitor(monitor.entry,"name",text)
                }
                Pick {
                    objectName:"stationMonitorPoint"+monitor.index;Accessible.name:"监控变量"
                    options:pane.options(false).filter(o=>o.key===chosen || !pane.monitors.some(m=>m.variableKey===o.key))
                    chosen:monitor.entry.variableKey || "";optional:false
                    onPicked:key=>pane.page.setMonitor(monitor.entry,key)
                }
                Field {
                    objectName:"stationMonitorUnit"+monitor.index; Accessible.name:"监控单位"
                    Layout.fillWidth:false;Layout.preferredWidth:58
                    text:monitor.entry.unit ?? monitor.point?.unit ?? ""
                    placeholderText:"单位";onTextEdited:pane.page.editMonitor(monitor.entry,"unit",text)
                }
                Btn {
                    objectName:"stationMonitorRemove"+monitor.index;text:"移除";danger:true;plain:true;pad:6
                    onClicked:pane.page.setMonitor(monitor.entry,"")
                }
            }
        }
        Pick {
            objectName:"stationMonitorAdd";Accessible.name:"添加监控变量"
            visible:pane.monitors.length<pane.page.monitorLimit
            options:pane.monitorChoices;enabled:options.length>0
            placeholder:!pane.st?.deviceId ? "请先绑定设备" : enabled ? "＋ 选择监控变量" : "没有可添加的可读变量"
            onPicked:key=>{if(key)pane.page.setMonitor(null,key)}
        }
        Txt {
            visible:pane.monitors.length>pane.page.monitorLimit
            text:"卡片只显示前 "+pane.page.monitorLimit+" 项，请移除多余监控";color:pane.theme.amber
        }
    }

    Section {
        visible: !!pane.st && pane.ln.params.length>0
        Repeater{
            model:pane.st?pane.ln.params:[];delegate:RowLayout{
                id:binding;required property var modelData;Layout.fillWidth:true
                Txt{text:binding.modelData.name+" · 写入变量"}
                Pick{objectName:"stationParamPoint"+binding.modelData.id;options:pane.options(true);chosen:pane.st?.paramBindings?.[binding.modelData.id]||""
                    onPicked:key=>pane.page.alterOwner(s=>{s.paramBindings=Object.assign({},s.paramBindings);s.paramBindings[binding.modelData.id]=key})}
            }
        }
    }

    Section {
        objectName: "lineParametersSection"
        visible: !pane.st
        RowLayout {
            Layout.fillWidth: true
            spacing: 8
            Glyph { name: "sliders"; size: 17; color: pane.theme.accentInk }
            Head{text:"整线参数"}
            Txt{Layout.fillWidth:true;font.pixelSize:12;text:pane.ln.params.length?pane.ln.params.length+" 项 · 统一下发":"统一下发"}
            Btn{id:addParameter;objectName:"lineParamAdd";implicitHeight:30;pad:9;text:"＋ 添加参数";onClicked:pane.page.alter(l=>l.params.push(pane.page.schema.parameter()))}
        }
        Repeater{
            model:pane.st?0:pane.ln.params.length
            ColumnLayout{
                id:param;required property int index
                readonly property var dataRow:pane.ln.params[index]||{}
                Layout.fillWidth:true;spacing:8
                RowLayout{
                    Layout.fillWidth:true;spacing:8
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
    }
}
