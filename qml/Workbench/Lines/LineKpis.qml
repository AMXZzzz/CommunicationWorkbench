pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import QtQuick.Layouts
import "../../../remote/monitors.js" as Monitors

ColumnLayout {
    id: editor
    required property var page
    readonly property var theme: page.theme
    readonly property var metrics: page.active.kpis || []
    readonly property int singleRowWidth: 680
    property int dragging: -1
    property int insertion: -1
    spacing: 9

    // Separate adjacent metrics visually without changing their saved or drag order.
    function groupKey(metric) {
        if (metric?.source === "constant") return "constant"
        return metric?.deviceId ? "device:" + metric.deviceId : "unbound"
    }
    function edit(index, field, value) {page.alter(line=>line.kpis[index][field]=value)}
    function updateBinding(index, field, value) {
        const metric=metrics[index]
        if (metric[field]===value) return
        const owner=field==="variableKey" ? page.schema.variableOwner(value) : metric.deviceId
        const group=page.monitorPlan.byDevice.get(owner)
        if (!(field==="source" && value==="constant") && group?.length>=page.monitorLimit && !group.some(k=>k.kpiIndex===index)) {
            page.notify("该工站已配置 "+page.monitorLimit+" 项监控")
            return
        }
        page.alter(line=>{
            const item=line.kpis[index]
            Monitors.detachMonitorValue(line,item)
            item[field]=value
            item.deviceId=owner
        })
    }
    function removeMetric(index) {
        page.alter(line=>{
            Monitors.detachMonitorValue(line,line.kpis[index])
            line.kpis.splice(index,1)
        })
    }
    function move(from,to) {
        if(from===to || from<0 || to<0 || to>=metrics.length)return
        page.alter(line=>line.kpis.splice(to,0,line.kpis.splice(from,1)[0]))
    }
    function cancelDrag(){dragging=-1;insertion=-1}
    function track(handle,x,y){
        const pos=editor.mapFromItem(handle,x,y)
        if(pos.x<0 || pos.x>width || pos.y<0 || pos.y>height){insertion=-1;return}
        insertion=groups.count
        for(let i=0;i<groups.count;i++){
            const group=groups.itemAt(i)
            if(group && pos.y<group.y+group.rowCenter){insertion=i;break}
        }
    }
    function addMetric(){
        let name="新指标",i=1
        while(metrics.some(k=>k.name===name)) name="新指标 "+(++i)
        page.alter(line=>line.kpis.push(page.schema.metric(name)))
    }
    component Btn: VarAction {theme:editor.theme;implicitHeight:27;pad:7}
    component Field: VarInput {theme:editor.theme;Layout.minimumWidth:35;Layout.fillWidth:true}
    component Label: BenchText {theme:editor.theme}
    RowLayout {
        Layout.fillWidth: true
        spacing: 8
        Glyph { name: "monitor"; size: 17; color: editor.theme.accentInk }
        Label { text: "产线 KPI"; font.pixelSize: 14; font.weight: Font.DemiBold }
        Label {Layout.fillWidth:true;secondary:true;font.pixelSize:12;text:editor.metrics.length?editor.metrics.length+" 项 · 监控显示":"监控显示"}
        Btn {objectName:"addKpi";implicitHeight:30;pad:9;text:"＋ 添加指标";onClicked:editor.addMetric()}
    }
    Repeater {
        id: groups
        model: editor.metrics.length
        delegate: ColumnLayout {
            id: group
            required property int index
            readonly property var metric: editor.metrics[index] || ({})
            readonly property string owner: editor.groupKey(metric)
            readonly property var cardMetrics: metric.source!=="constant" ? editor.page.monitorPlan.byDevice.get(metric.deviceId) : null
            readonly property bool startsGroup: index === 0 || owner !== editor.groupKey(editor.metrics[index - 1])
            readonly property real rowCenter: row.y + row.height / 2
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.topMargin: startsGroup && index > 0 ? 9 : 0
            spacing: 8

            RowLayout {
                objectName: "kpiGroup" + group.index
                visible: group.startsGroup
                Layout.fillWidth: true
                spacing: 9
                Glyph {
                    name: group.owner === "constant" ? "layers" : "devices"
                    size: 15
                    color: editor.theme.accentInk
                }
                Label {
                    objectName: "kpiOwner" + group.index
                    Layout.minimumWidth: 0
                    text: group.owner === "constant" ? "常量" : group.owner === "unbound" ? "待绑定变量"
                          : editor.page.schema.deviceName(group.metric.deviceId)
                    color: editor.theme.accentInk
                    font.weight: Font.DemiBold
                }
                Label {
                    visible: !!group.cardMetrics
                    text: "卡片监控 "+(group.cardMetrics?.length || 0)+" / "+editor.page.monitorLimit
                    secondary:true;color:group.cardMetrics?.length>editor.page.monitorLimit ? editor.theme.amber : editor.theme.muted
                }
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: editor.theme.line }
            }
            Rectangle {
                id: row
                objectName: "kpiRow" + group.index
                readonly property bool wide: width >= editor.singleRowWidth
                Layout.fillWidth: true
                implicitHeight: fields.implicitHeight + 14
                radius: editor.theme.buttonRadius
                color: editor.dragging === group.index ? editor.theme.accentSoft : editor.theme.elevated
                border.color: editor.dragging === group.index ? editor.theme.accent : "transparent"
                Rectangle {anchors {left:parent.left;right:parent.right;top:parent.top} height:2;color:editor.theme.accent;visible:editor.insertion===group.index}
                Rectangle {anchors {left:parent.left;right:parent.right;bottom:parent.bottom} height:2;color:editor.theme.accent;visible:editor.insertion===groups.count && group.index===groups.count-1}
                GridLayout {
                    id: fields
                    x: 8; y: 7; width: parent.width - 16
                    columns: row.wide ? 3 : 2
                    rowSpacing: 7
                    columnSpacing: 10

                    RowLayout {
                        Layout.row: 0; Layout.column: 0
                        Layout.fillWidth: !row.wide
                        Layout.preferredWidth: row.wide ? Math.round(fields.width * 0.27) : 1
                        spacing: 6
                        MouseArea {
                            id:grip;objectName:"kpiGrip"+group.index
                            Layout.preferredWidth:21;Layout.preferredHeight:28
                            hoverEnabled:true;preventStealing:true;cursorShape:pressed?Qt.ClosedHandCursor:Qt.OpenHandCursor
                            Accessible.name:"拖动 "+(group.metric.name||"指标")
                            onPressed:mouse=>{forceActiveFocus();editor.dragging=group.index;editor.track(grip,mouse.x,mouse.y)}
                            onPositionChanged:mouse=>{if(pressed && editor.dragging>=0)editor.track(grip,mouse.x,mouse.y)}
                            onReleased:mouse=>{
                                const from=editor.dragging
                                if(from>=0){editor.track(grip,mouse.x,mouse.y);const target=editor.insertion;editor.cancelDrag();if(target>=0)editor.move(from,target>from?target-1:target)}
                            }
                            onCanceled:editor.cancelDrag()
                            Keys.onEscapePressed:editor.cancelDrag()
                            Glyph { anchors.centerIn: parent; name: "grip"; size: 15; color: grip.containsMouse ? editor.theme.accentInk : editor.theme.dim }
                        }
                        Field {objectName:"kpiName"+group.index;Accessible.name:"指标名称";placeholderText:"指标名称";text:group.metric.name||"";onTextEdited:editor.edit(group.index,"name",text)}
                    }
                    RowLayout {
                        Layout.row: row.wide ? 0 : 1
                        Layout.column: row.wide ? 1 : 0
                        Layout.columnSpan: row.wide ? 1 : 2
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        spacing: 8
                        LineChoice {objectName:"kpiSource"+group.index;Layout.preferredWidth:80;theme:editor.theme;options:[{key:"variable",label:"变量"},{key:"constant",label:"常量"}];optional:false
                            chosen:group.metric.source||"variable";onPicked:key=>editor.updateBinding(group.index,"source",key)}
                        LineChoice {objectName:"kpiPoint"+group.index;visible:group.metric.source!=="constant";Layout.fillWidth:true;Layout.minimumWidth:70;theme:editor.theme
                            options:editor.page.schema.kpiOptions().filter(o=>{
                                const owner=editor.page.schema.variableOwner(o.key)
                                const card=editor.page.monitorPlan.byDevice.get(owner)
                                return !card || owner===group.metric.deviceId || card.length<editor.page.monitorLimit
                            });chosen:group.metric.variableKey||""
                            contextPrefix: group.metric.deviceId ? editor.page.schema.deviceName(group.metric.deviceId) + " · " : ""
                            selectionValid:!chosen || (!!group.metric.deviceId && editor.page.schema.variableOwner(chosen)===group.metric.deviceId)
                            onPicked:key=>editor.updateBinding(group.index,"variableKey",key)}
                        Field {objectName:"kpiConstant"+group.index;visible:group.metric.source==="constant";Accessible.name:"指标常量";placeholderText:"常量";text:String(group.metric.constant??"");onTextEdited:editor.edit(group.index,"constant",text)}
                        Field {objectName:"kpiUnit"+group.index;Layout.fillWidth:false;Layout.preferredWidth:62;Accessible.name:"指标单位";placeholderText:"单位";text:group.metric.unit||"";onTextEdited:editor.edit(group.index,"unit",text)}
                    }
                    RowLayout {
                        Layout.row: 0; Layout.column: row.wide ? 2 : 1
                        spacing: 3
                        Btn {plain:true;objectName:"kpiUp"+group.index;text:"↑";Accessible.name:"上移 "+(group.metric.name||"");enabled:group.index>0;onClicked:editor.move(group.index,group.index-1)}
                        Btn {plain:true;objectName:"kpiDown"+group.index;text:"↓";Accessible.name:"下移 "+(group.metric.name||"");enabled:group.index+1<groups.count;onClicked:editor.move(group.index,group.index+1)}
                        Btn {plain:true;objectName:"kpiDelete"+group.index;text:"删除";danger:true;onClicked:editor.removeMetric(group.index)}
                    }
                }
            }
        }
    }
}
