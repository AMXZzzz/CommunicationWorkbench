pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Mes
import QtQuick.Layouts

ColumnLayout {
    id: editor
    required property var page
    readonly property var theme: page.theme
    readonly property var metrics: page.active.kpis || []
    property int dragging: -1
    property int insertion: -1
    spacing: 7
    function edit(index, field, value) {page.alter(line=>line.kpis[index][field]=value)}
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
            if(group && pos.y<group.y+group.height/2){insertion=i;break}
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
        Layout.fillWidth:true;spacing:9
        Label {text:"产线 KPI";font.pixelSize:13;font.weight:Font.DemiBold}
        Label {Layout.fillWidth:true;secondary:true;font.pixelSize:12;text:editor.metrics.length?editor.metrics.length+" 项 · 监控显示":"监控显示"}
        Btn {objectName:"addKpi";implicitHeight:30;pad:9;text:"＋ 添加指标";onClicked:editor.addMetric()}
    }
    Repeater {
        id:groups
        model:editor.metrics.length
        delegate:Rectangle {
            id:group
            required property int index
            readonly property var metric:editor.metrics[index] || ({})
            Layout.fillWidth:true
            implicitHeight:fields.implicitHeight+12
            radius:5;color:editor.dragging===index?editor.theme.accentSoft:editor.theme.recessed
            border.color:editor.dragging===index?editor.theme.accent:editor.theme.line
            Rectangle {anchors {left:parent.left;right:parent.right;top:parent.top} height:2;color:editor.theme.accent;visible:editor.insertion===group.index}
            Rectangle {anchors {left:parent.left;right:parent.right;bottom:parent.bottom} height:2;color:editor.theme.accent;visible:editor.insertion===groups.count && group.index===groups.count-1}
            GridLayout {
                id:fields;x:6;y:6;width:parent.width-12
                columns:width>=760?2:1;rowSpacing:5;columnSpacing:9
                RowLayout {
                    Layout.fillWidth:true;spacing:5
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
                        Text{anchors.centerIn:parent;text:"⠿";color:grip.containsMouse?editor.theme.accentInk:editor.theme.dim;font.pixelSize:17}
                    }
                    Field {objectName:"kpiName"+group.index;Accessible.name:"指标名称";placeholderText:"指标名称";text:group.metric.name||"";onTextEdited:editor.edit(group.index,"name",text)}
                    Btn {objectName:"kpiUp"+group.index;text:"↑";Accessible.name:"上移 "+(group.metric.name||"");enabled:group.index>0;onClicked:editor.move(group.index,group.index-1)}
                    Btn {objectName:"kpiDown"+group.index;text:"↓";Accessible.name:"下移 "+(group.metric.name||"");enabled:group.index+1<groups.count;onClicked:editor.move(group.index,group.index+1)}
                    Btn {objectName:"kpiDelete"+group.index;text:"删除";danger:true;onClicked:editor.page.alter(line=>line.kpis.splice(group.index,1))}
                }
                RowLayout {
                    Layout.fillWidth:true;spacing:5
                    LineChoice {objectName:"kpiSource"+group.index;Layout.preferredWidth:80;theme:editor.theme;options:[{key:"variable",label:"变量"},{key:"constant",label:"常量"}];optional:false
                        chosen:group.metric.source||"variable";onPicked:key=>editor.edit(group.index,"source",key)}
                    LineChoice {objectName:"kpiPoint"+group.index;visible:group.metric.source!=="constant";Layout.fillWidth:true;Layout.minimumWidth:70;theme:editor.theme
                        options:editor.page.schema.kpiOptions();chosen:group.metric.variableKey||""
                        selectionValid:!chosen || (!!group.metric.deviceId && editor.page.schema.variableOwner(chosen)===group.metric.deviceId)
                        onPicked:key=>editor.page.alter(line=>{
                            const kpi=line.kpis[group.index]
                            kpi.variableKey=key
                            kpi.deviceId=editor.page.schema.variableOwner(key)
                        })}
                    Field {objectName:"kpiConstant"+group.index;visible:group.metric.source==="constant";Accessible.name:"指标常量";placeholderText:"常量";text:String(group.metric.constant??"");onTextEdited:editor.edit(group.index,"constant",text)}
                    Field {objectName:"kpiUnit"+group.index;Layout.fillWidth:false;Layout.preferredWidth:62;Accessible.name:"指标单位";placeholderText:"单位";text:group.metric.unit||"";onTextEdited:editor.edit(group.index,"unit",text)}
                }
            }
        }
    }
}
