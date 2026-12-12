pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/BindingCatalog.js" as BindingCatalog

WorkbenchPopup {
    id: picker
    required property var devices
    required property var variableRows
    property string lineId: ""
    property string lineName: ""
    property var lineConfig:null
    property string originalDevice:""
    property string originalRecord:""
    readonly property var publishedRecord: (lineConfig?.solos||[]).find((s,i)=>(s.id||("legacy-solo:"+lineId+":"+i))===soloId)
    function signature(record){
        if(!record)return ""
        return JSON.stringify([record.deviceId,record.name||"",Array.from(record.metrics||[],m=>[m.variableKey,m.label||"",m.unit||""])])
    }
    readonly property bool changedElsewhere: !!soloId && !!lineConfig && signature(publishedRecord)!==originalRecord
    property string soloId: ""
    property string deviceId: ""
    property string displayOverride: ""
    property var metrics: []
    property var routes: []
    property var readable: []
    property string routeRevision: ""
    property string pointRevision: ""
    property string query: ""
    property bool confirmingRemoval: false
    readonly property bool narrow: width < 670
    property bool showMetrics: false
    readonly property var currentDevice: routes.find(d=>d.id===deviceId)
    readonly property var filtered: {
        const q=query.trim().toLowerCase()
        return q?readable.filter(v=>(v.name+" "+v.address).toLowerCase().includes(q)):readable
    }
    readonly property var pointByKey: new Map(readable.map(v=>[v.key,v]))
    readonly property bool valid: !changedElsewhere && !!currentDevice && metrics.every(m=>pointByKey.has(m.variableKey)) &&
        new Set(metrics.map(m=>m.variableKey)).size===metrics.length
    signal saved(string lineId,string soloId,var binding)
    signal removed(string lineId,string soloId)
    signal navigate(string page)
    signal configureVariables(string deviceId)
    parent: Overlay.overlay
    anchors.centerIn: parent
    modal:true;focus:true;closePolicy:Popup.CloseOnEscape
    padding:18;width:Math.min(840,parent?parent.width-28:840);height:Math.min(548,parent?parent.height-28:548)
    background:Rectangle{color:picker.theme.surface;radius:9;border.color:picker.theme.borderStrong}
    scrimColor: "#80060910"

    function refresh(){
        const used=new Set((lineConfig?.stations||[]).concat(lineConfig?.solos||[]).map(r=>r.deviceId))
        const list=devices.filter(d=>d.id && (d.id===originalDevice || !used.has(d.id))).map(d=>({id:String(d.id),name:d.name,protocol:d.protocol||"",endpoint:d.endpoint||"",station:d.station}))
        const r=JSON.stringify(list)
        if(r!==routeRevision){routes=list;routeRevision=r}
        const catalog=BindingCatalog.create(devices,variableRows)
        const values=variableRows.filter(v=>!!BindingCatalog.point(catalog,v.key,deviceId,"read")).map(v=>({key:String(v.key),name:v.name,address:v.address||"",kind:v.kind||"",unit:v.unit||""}))
        const stamp=JSON.stringify(values)
        if(stamp!==pointRevision){readable=values;pointRevision=stamp}
    }
    onDevicesChanged:if(visible)refresh()
    onVariableRowsChanged:if(visible)refresh()
    onLineConfigChanged:if(visible)refresh()
    function showFor(targetLine,originalId,record){
        showMetrics=false
        lineId=targetLine;soloId=originalId||"";deviceId=record?.deviceId||"";originalDevice=deviceId;originalRecord=signature(publishedRecord||record)
        query="";confirmingRemoval=false;refresh()
        displayOverride=record?.name && record.name!==currentDevice?.name ? record.name:""
        metrics=(record?.metrics||[]).map(m=>{
            const v=pointByKey.get(m?.variableKey)
            return {variableKey:m?.variableKey||"",label:m?.label&&m.label!==v?.name?m.label:"",unit:m?.unit&&m.unit!==v?.unit?m.unit:""}
        })
        open()
    }
    function chooseDevice(id){
        if(deviceId===id)return
        deviceId=id;displayOverride="";metrics=[];query="";refresh()
    }
    function togglePoint(key) {
        const i=metrics.findIndex(m=>m.variableKey===key)
        if(i>=0)removePoint(i)
        else if(pointByKey.has(key))metrics=metrics.concat([{variableKey:key,label:"",unit:""}])
    }
    function removePoint(index){const copy=metrics.slice();copy.splice(index,1);metrics=copy}
    function movePoint(from,to){
        if(to<0 || to>=metrics.length)return
        const copy=metrics.slice();copy.splice(to,0,copy.splice(from,1)[0]);metrics=copy
    }
    function setField(index,key,value){
        const copy=metrics.slice()
        const m=Object.assign({},copy[index]);m[key]=value;copy[index]=m;metrics=copy
    }
    function resume(){refresh();open()}
    function go(page){
        close()
        if(page==="variables")configureVariables(deviceId)
        else navigate(page)
    }
    function commit(){
        refresh()
        if(!valid)return
        const record={id:soloId||"solo-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2),deviceId:deviceId,
            metrics:metrics.map(m=>{const n={variableKey:m.variableKey};if(m.label.trim())n.label=m.label.trim();if(m.unit.trim())n.unit=m.unit.trim();return n})}
        if(displayOverride.trim())record.name=displayOverride.trim()
        close();saved(lineId,soloId,record)
    }
    component Caption:Text{font.family:picker.theme.font;font.pixelSize:12;color:picker.theme.muted;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight}
    component Btn:VarAction{theme:picker.theme}
    component Input:VarInput{theme:picker.theme}
    component Frame:Rectangle{color:picker.theme.recessed;border.color:picker.theme.line;radius:6}
    contentItem:ColumnLayout{
        spacing:picker.height<360?5:10
        RowLayout{
            Layout.fillWidth:true
            Caption{text:picker.soloId?"编辑离散设备":"添加离散设备";font.pixelSize:17;font.weight:Font.DemiBold;color:picker.theme.ink}
            Caption{Layout.fillWidth:true;Layout.minimumWidth:0;text:picker.lineName}
            Btn{objectName:"soloVariablesTab";visible:picker.narrow;text:"可读变量 "+picker.readable.length;primary:!picker.showMetrics;onClicked:picker.showMetrics=false}
            Btn{objectName:"soloMetricsTab";visible:picker.narrow;text:"卡片指标 "+picker.metrics.length;primary:picker.showMetrics;onClicked:picker.showMetrics=true}
            Btn{text:"关闭";plain:true;onClicked:picker.close()}
        }
        Caption{visible:picker.changedElsewhere;Layout.fillWidth:true;text:"该设备卡已被其他会话修改，请重新打开。";color:picker.theme.amber}
        GridLayout{
            columns:2;Layout.fillWidth:true;rowSpacing:5;columnSpacing:12
            Caption{text:"绑定设备"}Caption{text:"显示名称"}
            LineChoice{
                objectName:"soloDevicePick";theme:picker.theme;Layout.fillWidth:true;Layout.preferredWidth:1;Layout.minimumWidth:0
                chosen:picker.deviceId;placeholder:"选择设备";options:BindingCatalog.deviceChoices(picker.routes)
                onPicked:key=>picker.chooseDevice(key)
            }
            Input{objectName:"soloDisplayName";Layout.fillWidth:true;Layout.preferredWidth:1;Layout.minimumWidth:0;enabled:!!picker.currentDevice
                text:picker.displayOverride;placeholderText:picker.currentDevice?.name||"跟随设备名称";onTextEdited:picker.displayOverride=text}
        }
        RowLayout{
            Layout.fillWidth:true;Layout.fillHeight:true;spacing:10
            Frame{
                visible:!picker.narrow||!picker.showMetrics
                Layout.fillWidth:true;Layout.preferredWidth:picker.width*.41;Layout.minimumWidth:0;Layout.fillHeight:true
                ColumnLayout{
                    anchors.fill:parent;anchors.margins:8;spacing:6
                    Caption{visible:!picker.narrow;Layout.fillWidth:true;text:"可读变量  "+picker.readable.length;font.weight:Font.DemiBold;color:picker.theme.ink}
                    Input{visible:picker.readable.length>0;Layout.fillWidth:true;objectName:"soloFind";placeholderText:"搜索名称或地址";text:picker.query;onTextEdited:picker.query=text}
                    ListView{
                        id:available;objectName:"soloAvailable";Layout.fillWidth:true;Layout.fillHeight:true;clip:true;model:picker.filtered
                        ScrollBar.vertical:ScrollBar{}
                        delegate:AbstractButton{
                            id:choice;required property var modelData;required property int index
                            readonly property bool selected:picker.metrics.some(m=>m.variableKey===modelData.key)
                            objectName:"soloPoint"+index;width:available.width;height:43
                            Accessible.name:modelData.name;Accessible.checkable:true;Accessible.checked:selected
                            onClicked:picker.togglePoint(modelData.key)
                            background:Rectangle{radius:4;color:choice.selected?picker.theme.accentSoft:choice.hovered?picker.theme.elevated:"transparent"}
                            contentItem:RowLayout{
                                anchors.fill:parent;anchors.leftMargin:5;anchors.rightMargin:5;spacing:6
                                Rectangle{
                                    implicitWidth:16;implicitHeight:16;radius:3;color:choice.selected?picker.theme.accent:"transparent";border.color:choice.selected?picker.theme.accent:picker.theme.borderStrong
                                    Caption{anchors.centerIn:parent;text:choice.selected?"✓":"";color:picker.theme.accentText}
                                }
                                ColumnLayout{Layout.fillWidth:true;spacing:1
                                    Caption{Layout.fillWidth:true;text:choice.modelData.name;color:picker.theme.ink}
                                    Caption{Layout.fillWidth:true;text:choice.modelData.address+" · "+choice.modelData.kind;font.family:picker.theme.mono;font.pixelSize:11}
                                }
                            }
                        }
                    }
                    ColumnLayout{
                        visible:!picker.filtered.length;Layout.alignment:Qt.AlignHCenter;Layout.fillHeight:true;spacing:6
                        Caption{Layout.alignment:Qt.AlignHCenter;text:!picker.routes.length?"尚无设备":!picker.currentDevice?(picker.deviceId?"所选设备已移除":"请选择设备"):picker.query?"没有匹配的变量":"当前设备没有可读变量"}
                        Btn{objectName:"soloManageEmpty";visible:!picker.routes.length||!!picker.currentDevice&&!picker.readable.length;text:!picker.routes.length?"设备管理":"变量配置";onClicked:picker.go(!picker.routes.length?"devices":"variables")}
                        Item{Layout.fillHeight:true}
                    }
                }
            }
            Frame{
                visible:!picker.narrow||picker.showMetrics
                Layout.fillWidth:true;Layout.preferredWidth:picker.width*.56;Layout.minimumWidth:0;Layout.fillHeight:true
                ColumnLayout{
                    anchors.fill:parent;anchors.margins:8;spacing:6
                    RowLayout{
                        visible:!picker.narrow;Layout.fillWidth:true
                        Caption{Layout.fillWidth:true;text:"卡片指标  "+picker.metrics.length;font.weight:Font.DemiBold;color:picker.theme.ink}
                        Caption{text:"按此顺序显示"}
                    }
                    ListView{
                        id:picks;objectName:"soloPicked";Layout.fillWidth:true;Layout.fillHeight:true;clip:true;spacing:6;model:picker.metrics.length
                        ScrollBar.vertical:ScrollBar{}
                        delegate:Rectangle{
                            id:metric;required property int index;readonly property var row:picker.metrics[index]||{}
                            readonly property var variable:picker.pointByKey.get(row.variableKey)
                            width:picks.width;height:76;radius:5;color:picker.theme.surface;border.color:variable?picker.theme.line:picker.theme.amber
                            ColumnLayout{
                                anchors.fill:parent;anchors.margins:5;spacing:3
                                RowLayout{Layout.fillWidth:true;spacing:4
                                    Caption{Layout.fillWidth:true;color:metric.variable?picker.theme.ink:picker.theme.amber;text:(metric.index+1)+"　"+(metric.variable?.name||("失效点位 · "+(metric.row.variableKey||"未绑定")))}
                                    Btn{objectName:"soloUp"+metric.index;pad:5;implicitHeight:24;text:"↑";enabled:metric.index>0;Accessible.name:"向前移动指标";onClicked:picker.movePoint(metric.index,metric.index-1)}
                                    Btn{objectName:"soloDown"+metric.index;pad:5;implicitHeight:24;text:"↓";enabled:metric.index<picker.metrics.length-1;Accessible.name:"向后移动指标";onClicked:picker.movePoint(metric.index,metric.index+1)}
                                    Btn{objectName:"soloDrop"+metric.index;pad:5;implicitHeight:24;text:"移除";onClicked:picker.removePoint(metric.index)}
                                }
                                RowLayout{Layout.fillWidth:true;spacing:4
                                    Caption{text:"标签"}Input{objectName:"soloLabel"+metric.index;Layout.fillWidth:true;Layout.minimumWidth:30;text:metric.row.label||"";placeholderText:metric.variable?.name||"指标名称";onTextEdited:picker.setField(metric.index,"label",text)}
                                    Caption{text:"单位"}Input{objectName:"soloUnit"+metric.index;Layout.preferredWidth:64;text:metric.row.unit||"";placeholderText:metric.variable?.unit||"—";onTextEdited:picker.setField(metric.index,"unit",text)}
                                }
                            }
                        }
                        Caption{anchors.centerIn:parent;visible:!picks.count;text:picker.narrow?"在「可读变量」中勾选要显示的指标":"勾选左侧变量以添加指标"}
                    }
                }
            }
        }
        RowLayout{
            Layout.fillWidth:true;spacing:6
            Btn{objectName:"soloUnlink";visible:!!picker.soloId&&!picker.confirmingRemoval;text:"解除绑定";danger:true;onClicked:picker.confirmingRemoval=true}
            Caption{Layout.fillWidth:true;color:picker.confirmingRemoval?picker.theme.red:picker.theme.muted;text:picker.confirmingRemoval?"从当前产线移除此设备卡片？":picker.metrics.some(m=>!picker.pointByKey.has(m.variableKey))?"请移除失效点位或重新选择设备":""}
            Btn{objectName:"soloCancel";text:"取消";onClicked:picker.confirmingRemoval?picker.confirmingRemoval=false:picker.close()}
            Btn{objectName:"soloAccept";text:picker.confirmingRemoval?"确认解除":"保存";danger:picker.confirmingRemoval;primary:!danger
                enabled:!picker.changedElsewhere && (picker.confirmingRemoval || picker.valid);onClicked: {if(picker.confirmingRemoval){picker.close();picker.removed(picker.lineId,picker.soloId)}else picker.commit()}}
        }
    }
}
