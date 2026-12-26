pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Mes
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import "../Domain/WebExchange.js" as Exchange
import "../../../remote/monitors.js" as Monitors

Item {
    id: page
    required property var theme
    property var devices: []
    property var variableRows: []
    property var activeAlarms: []
    property var fileStore: null
    property var lines: []
    readonly property int lineCount: lines.length
    readonly property alias schema: dataModel
    property int selectedLine: 0
    property string selectedStationId: ""
    property var working: ({})
    property var baselines: ({})
    readonly property int draftCount:Object.keys(working).length
    readonly property bool hasDrafts:draftCount>0
    readonly property bool otherDrafts:draftCount>(dirty?1:0)
    property string addRoute:""
    property string addPosition:"end"
    property bool webExport:false
    property bool internalChange: false
    property var commitRecords:null
    property bool trackingProject: false
    readonly property var saved: selectedLine>=0 && selectedLine<lines.length ? dataModel.normalize(lines[selectedLine],selectedLine) : dataModel.line("","empty")
    readonly property var active: working[saved.id] || saved
    readonly property int selectedStation: active.stations.findIndex(s=>s.id===selectedStationId)
    readonly property var station: selectedStation>=0 ? active.stations[selectedStation] : null
    readonly property var monitorPlan: Monitors.stationMonitorPlan(active)
    readonly property int monitorLimit: Monitors.stationMonitorLimit
    readonly property bool dirty: working[saved.id]!==undefined
    property string popupMode: ""
    property string problem: ""
    signal navigate(string page)
    signal notify(string message)
    signal openDeviceVariables(string deviceId)

    LineSchema{id:dataModel;devices:page.devices;variableRows:page.variableRows}
    Component.onCompleted: {selectedLine=lines.length?0:-1;trackingProject=true}
    onLinesChanged: {
        if(trackingProject && !internalChange){
            working={};baselines={};selectedStationId=""
            selectedLine=lines.length?Math.max(0,Math.min(selectedLine,lines.length-1)):-1
        }
    }
    function assignLines(next){internalChange=true;lines=next;internalChange=false}
    function publish(next){
        for (const line of next) {
            if (lines.includes(line)) continue
            const issue = Monitors.stationMonitorPlan(line).problem
            if (issue) { problem=issue;notify(issue);return false }
        }
        const error=commitRecords?commitRecords(next):""
        if(error){problem=error;notify(error);return false}
        assignLines(next)
        return true
    }
    function setPublishedLines(records){
        const selected=saved.id
        assignLines(records)
        selectedLine=records.length?Math.max(0,records.findIndex(l=>l.id===selected)):-1
        if(!active.stations.some(s=>s.id===selectedStationId))selectedStationId=""
    }
    function sameRecord(a,b){
        // Imported JSON and a remote QVariantMap may use different property order.
        const ordered=(_,v)=>{
            if(!v || typeof v!=="object" || Array.isArray(v))return v
            const record={}
            for(const key of Object.keys(v).sort())record[key]=v[key]
            return record
        }
        return JSON.stringify(a,ordered)===JSON.stringify(b,ordered)
    }
    function updateSolos(lineId,solos){
        const index=lines.findIndex(l=>l.id===lineId)
        if(index<0)return false
        const next=lines.slice()
        next[index]=Object.assign({},lines[index],{solos:dataModel.clone(solos)})
        if(!publish(next))return false
        if(working[lineId]){
            const drafts=Object.assign({},working)
            drafts[lineId]=Object.assign({},drafts[lineId],{solos:dataModel.clone(solos)})
            working=drafts
            baselines=Object.assign({},baselines,{[lineId]:Object.assign({},baselines[lineId],{solos:dataModel.clone(solos)})})
        }
        return true
    }
    function alter(change){
        if(selectedLine<0 || !lines.length)return
        const next=dataModel.clone(active);change(next)
        const drafts=Object.assign({},working),bases=Object.assign({},baselines),id=saved.id
        if(!Object.hasOwnProperty.call(drafts,id))bases[id]=dataModel.clone(lines[selectedLine])
        if(sameRecord(next,dataModel.normalize(bases[id],selectedLine))){delete drafts[id];delete bases[id]}
        else drafts[id]=next
        working=drafts;baselines=bases
    }
    function alterOwner(change){const id=selectedStationId;alter(l=>change(id?l.stations.find(s=>s.id===id):l))}
    function setMonitor(entry,key) {
        if (!station?.deviceId) return
        const point = key ? dataModel.variable(key) : null
        if (key && (!point || dataModel.variableOwner(key) !== station.deviceId)) return
        alter(l=>Monitors.changeStationMonitor(l, l.stations[selectedStation], entry,
            point ? Object.assign({},point,{deviceId:station.deviceId}) : null, dataModel.uid("kpi")))
    }
    function editMonitor(entry,field,value) {
        alter(l=>{
            let metric = l.kpis[entry.kpiIndex]
            if (!metric) {
                const point = dataModel.variable(entry.variableKey)
                metric = Object.assign(dataModel.metric(point?.name || entry.variableKey),
                    {variableKey:entry.variableKey,deviceId:entry.deviceId,unit:point?.unit || ""})
                l.kpis.push(metric)
            }
            metric[field]=value
        })
    }
    function stationIssues(line){
        return line.stations.reduce((count,s)=>count+(!dataModel.catalog.byDevice[s.deviceId]
            ? 1 : dataModel.bindingStates(s).filter(state=>state==="invalid").length),0)
    }
    function countRules(l){return l.rules.length+l.stations.reduce((n,s)=>n+s.rules.length,0)}
    function deviceLabel(id){
        const device=dataModel.catalog.byDevice[id]
        return device ? device.protocol || "未配置协议" : id ? "设备引用已失效" : "未选择设备"
    }
    function editStationPoint(stationId, role) {
        selectedStationId = stationId
        Qt.callLater(() => {
            if (page.visible && page.selectedStationId === stationId)
                properties.openPoint(role)
        })
    }
    // Jump to the invalid binding reported by the MES monitor.
    function focusMissingPoint(lineId, stationId, role) {
        const lineIdx = lineId ? lines.findIndex(l => l.id === lineId) : selectedLine
        if (lineIdx >= 0 && lineIdx !== selectedLine) changeLine(lineIdx)
        if (stationId && active.stations.some(s => s.id === stationId)) {
            selectedStationId = stationId
            Qt.callLater(() => {
                topo.reveal(selectedStation)
                if (role && page.visible && page.selectedStationId === stationId)
                    properties.openPoint(role)
            })
        }
    }
    function requestRemoveStation(stationId) {
        if (!stationId || !active.stations.some(s => s.id === stationId)) return
        selectedStationId = stationId
        showPopup("removeStation")
    }
    function changeLine(i){selectedStationId="";selectedLine=i;topo.reset();inspector.contentY=0}
    function revert(all){
        const drafts=Object.assign({},working),bases=Object.assign({},baselines)
        delete drafts[saved.id];delete bases[saved.id];working=all?{}:drafts;baselines=all?{}:bases
        if(selectedStationId && !active.stations.some(s=>s.id===selectedStationId))selectedStationId=""
    }
    function save(){
        const next=lines.slice(),drafts=Object.assign({},working),bases=Object.assign({},baselines),problems=[],savedNames=[]
        for(const id of Object.keys(working)){
            const line=working[id],i=lines.findIndex(l=>l.id===id)
            if(i<0 || !sameRecord(lines[i],baselines[id])){problems.push(line.name+" 已被其他会话修改或移除，请还原后重新编辑");continue}
            if(!line.name.trim() || line.stations.some(s=>!s.name?.trim()) || line.kpis.some(k=>!k.name?.trim()) || line.params.some(p=>!p.name?.trim())){
                problems.push(line.name+" 的产线、工站、参数或指标名称为空");continue
            }
            next[i]=dataModel.clone(line);savedNames.push(line.name);delete drafts[id];delete bases[id]
        }
        if(savedNames.length && !publish(next))return
        working=drafts;baselines=bases
        notify((savedNames.length?"已保存 "+savedNames.join("、")+"。":"")+problems.join("；"))
    }
    function moveStation(from,to){
        if(from===to || from<0 || to<0 || from>=active.stations.length || to>=active.stations.length)return
        alter(l=>{const moved=l.stations.splice(from,1)[0];l.stations.splice(to,0,moved)})
    }
    function changeDevice(key){
        if(station){
            if(station.deviceId===key)return
            if(key && !dataModel.availableDevices(active,station.deviceId,"stations",station.id).some(d=>d.id===key)){notify("该设备已在本线上");return}
            alterOwner(s=>{s.deviceId=key;if(s.followDeviceName && key)s.name=dataModel.deviceName(key)
                s.bindings={state:"",start:"",stop:"",reset:""};s.paramBindings={};s.valueKey="";s.relatedKeys=[];s.rules.forEach(r=>r.variableKey="")})
        }else if(active.masterDeviceId!==key)alter(l=>{
            l.masterDeviceId=key
            l.stateKey=""
            l.params.forEach(p=>p.variableKey="")
            l.rules.forEach(r=>r.variableKey="")
        })
    }
    function duplicate(){
        const c=dataModel.clone(active);c.id=dataModel.uid("line");c.name+=" 副本"
        for(const st of c.stations){st.id=dataModel.uid("station");for(const r of st.rules)r.id=dataModel.uid("rule")}
        for(const r of c.rules)r.id=dataModel.uid("rule")
        if(publish(lines.concat([c]))){changeLine(lines.length-1);notify("已复制产线")}
    }
    function showPopup(mode){
        popupMode=mode;problem=""
        if(mode==="revertAll")modal.pendingDrafts=working
        newName.text=mode==="new"?"新产线 "+(lines.length+1):""
        if(mode==="station"){addRoute="";addPosition="end"}
        if(mode==="export" || mode==="import")transfer.text=mode==="export"?JSON.stringify(webExport?Exchange.exportLines(lines):lines,null,2):""
        modal.open()
    }
    function mergeLines(items){
        items=Exchange.parseLinePack(items,devices)
        dataModel.validateList(items)
        if(items.some(l=>l.id && working[l.id]))throw Error("导入涉及尚未保存的产线，请先保存或还原")
        const next=lines.slice();let first=-1
        for(const incoming of items){
            let idx=incoming.id?next.findIndex(l=>l.id===incoming.id):-1
            const raw=dataModel.clone(incoming)
            if(!raw.id)raw.id=dataModel.uid("line")
            const normalized=dataModel.normalize(raw,idx<0?next.length:idx)
            if(idx<0){idx=next.length;next.push(normalized)}else next[idx]=normalized
            if(first<0)first=idx
        }
        const drafts=Object.assign({},working);for(const item of items)if(item.id)delete drafts[item.id]
        if(!publish(next))throw Error(problem)
        working=drafts;changeLine(first);notify("已导入 "+items.length+" 条产线")
    }
    function accept(){
        if(popupMode==="revertAll"){
            if(modal.pendingDrafts!==working){problem="草稿已变化，请取消后重新确认";return}
            revert(true)
            notify("已还原全部产线草稿")
        }else if(popupMode==="delete"){
            const next=lines.slice(),idx=selectedLine,id=saved.id;next.splice(idx,1)
            if(!publish(next))return
            const drafts=Object.assign({},working),bases=Object.assign({},baselines)
            delete drafts[id];delete bases[id];working=drafts;baselines=bases
            changeLine(next.length?Math.min(idx,next.length-1):-1)
        }else if(popupMode==="removeStation"){
            const idx=selectedStation;alter(l=>l.stations.splice(idx,1));selectedStationId=""
        }else if(popupMode==="new"){
            if(!newName.text.trim()){problem="请输入名称";return}
            if(!publish(lines.concat([dataModel.line(newName.text.trim())])))return
            changeLine(lines.length-1)
        }else if(popupMode==="station"){
            const device=dataModel.availableDevices(active,"","","").find(d=>d.id===addRoute)
            if(!device){problem="请从尚未加入本线的设备中选择";return}
            const st=dataModel.station(device.name),at=selectedStation<0 || addPosition==="end"?active.stations.length:selectedStation+(addPosition==="after"?1:0)
            st.deviceId=device.id;st.followDeviceName=true
            alter(l=>l.stations.splice(at,0,st));selectedStationId=st.id;Qt.callLater(()=>topo.reveal(selectedStation))
        }else if(popupMode==="import"){
            try{mergeLines(JSON.parse(transfer.text))}catch(e){problem=e.message||String(e);return}
        }
        modal.close()
    }
    component Txt:Text{font.family:page.theme.font;font.pixelSize:14;color:page.theme.ink;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight}
    component Small:Txt{font.pixelSize:13;color:page.theme.muted}
    component Act:VarAction{theme:page.theme}
    component Field:VarInput{theme:page.theme}
    component Sep:Rectangle{Layout.fillWidth:true;implicitHeight:1;color:page.theme.line}
    component Badge:Rectangle{
        id:tag;property string label;property color shade:page.theme.okInk
        implicitHeight:21;implicitWidth:tt.implicitWidth+11;radius:3;color:Qt.alpha(shade,.13);border.color:Qt.alpha(shade,.43)
        Small{id:tt;anchors.centerIn:parent;text:tag.label;color:tag.shade;font.pixelSize:11}
    }
    ColumnLayout{
        anchors.fill:parent;spacing:0
        Rectangle{
            Layout.fillWidth:true;implicitHeight:50;color:page.theme.surface
            Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:page.theme.line}
            ActionStrip{
                anchors.fill:parent;anchors.leftMargin:16;anchors.rightMargin:16;spacing:8
                Txt{text:"产线配置";font.pixelSize:15;font.weight:Font.DemiBold}
                WorkbenchComboBox {
                    objectName:"compactLinePicker";theme:page.theme;visible:page.width<800 && page.lineCount>0
                    Layout.preferredWidth:132;model:page.lines.map((line,i)=>{
                        const draft=page.working[line.id||"legacy-line-"+i]
                        return draft?"● "+draft.name:line.name
                    });currentIndex:page.selectedLine
                    Accessible.name:"选择产线";onActivated:index=>page.changeLine(index)
                }
                Small{Layout.fillWidth:true;visible:page.width>930;text:"点击整线或工站修改属性"}
                Item{visible:page.width<=930;Layout.fillWidth:true}
                Act{text:page.width<800?"导出":"导出 JSON";Accessible.name:"导出 JSON";enabled:page.lines.length>0;onClicked:{page.webExport=false;page.fileStore?exporter.open():page.showPopup("export")}}
                Act{text:page.width<800?"导出 Web":"导出 Web JSON";Accessible.name:"导出 Web JSON";enabled:page.lines.length>0;onClicked:{page.webExport=true;page.fileStore?exporter.open():page.showPopup("export")}}
                Act{text:page.width<800?"导入":"导入 JSON";Accessible.name:"导入 JSON";onClicked:page.fileStore?importer.open():page.showPopup("import")}
                Act{text:page.width<800?"返回监控":"← 返回 MES 监控";onClicked:page.navigate("mes")}
                Act{objectName:"lineAdd";text:"＋ 新建产线";primary:true;onClicked:page.showPopup("new")}
            }
        }
        RowLayout{
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:14;spacing:13
            Rectangle{
                visible:page.width>=800;Layout.preferredWidth:page.width>=1100?236:page.width>=880?200:157;Layout.fillHeight:true;radius:7;color:page.theme.surface;border.color:page.theme.line;clip:true
                ColumnLayout{
                    anchors.fill:parent;anchors.margins:1;spacing:0
                    RowLayout{Layout.fillWidth:true;Layout.preferredHeight:39;Layout.leftMargin:13;Layout.rightMargin:13;Small{Layout.fillWidth:true;text:"产线列表"}Small{text:String(page.lineCount)}}
                    Sep{}
                    ListView{
                        id:rail;Layout.fillWidth:true;Layout.fillHeight:true;clip:true;model:page.lines.length;ScrollBar.vertical:ScrollBar{}
                        delegate:AbstractButton{
                            id:lineRow;required property int index
                            readonly property var row:page.working[page.lines[index]?.id||"legacy-line-"+index] || (page.lines[index]?page.schema.normalize(page.lines[index],index):null)
                            readonly property int issues:row?page.stationIssues(row):0
                            objectName:"lineSelect"+index;width:rail.width;height:63;onClicked:page.changeLine(index)
                            background:Rectangle{color:page.selectedLine===lineRow.index?page.theme.accentSoft:lineRow.hovered?page.theme.elevated:"transparent";Rectangle{visible:page.selectedLine===lineRow.index;width:3;height:parent.height;color:page.theme.accent}Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:page.theme.line}}
                            contentItem:ColumnLayout{
                                anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:9;anchors.topMargin:6;anchors.bottomMargin:6;spacing:2
                                RowLayout{Layout.fillWidth:true
                                    Small{visible:!!page.working[lineRow.row?.id];text:"●";color:page.theme.amber;Accessible.name:"未保存"}
                                    Txt{Layout.fillWidth:true;text:lineRow.row?.name||"";font.weight:Font.DemiBold}
                                    Badge{visible:lineRow.issues>0 || !lineRow.row?.stations.length;label:lineRow.issues?lineRow.issues+" 处待检查":"空线";shade:lineRow.issues?page.theme.amber:page.theme.muted}}
                                Small{Layout.fillWidth:true;text:lineRow.row?lineRow.row.stations.length+" 工站 · "+lineRow.row.solos.length+" 离散 · "+page.countRules(lineRow.row)+" 条报警":""}
                            }
                        }
                    }
                }
            }
            Rectangle{
                Layout.fillWidth:true;Layout.fillHeight:true;radius:8;color:page.theme.workspacePanel;border.color:page.theme.line;clip:true
                Column{
                    anchors.centerIn:parent;visible:!page.lines.length;spacing:10
                    Txt{anchors.horizontalCenter:parent.horizontalCenter;text:"还没有产线";color:page.theme.muted}
                    Act{visible:page.hasDrafts;text:"清除已移除产线的本地草稿";onClicked:page.showPopup("revertAll")}
                    Act{objectName:"lineFirst";text:"＋ 新建第一条产线";primary:true;onClicked:page.showPopup("new")}
                }
                ColumnLayout{
                    anchors.fill:parent;anchors.margins:1;spacing:0;visible:page.lines.length>0
                    RowLayout{
                        Layout.fillWidth:true;Layout.preferredHeight:54;Layout.leftMargin:14;Layout.rightMargin:14;spacing:7
                        Field{objectName:"lineName";Layout.preferredWidth:Math.min(205,page.width*.18);text:page.active.name;Accessible.name:"产线名称";onTextEdited:page.alter(l=>l.name=text)}
                        Small{Layout.fillWidth:true;text:page.active.stations.length+" 工站 · "+page.countRules(page.active)+" 条报警规则"}
                        Act{text:"复制产线";onClicked:page.duplicate()}Act{text:"删除产线";danger:true;onClicked:page.showPopup("delete")}
                    }
                    Sep{}
                    Rectangle{
                        objectName:"lineTopologyPanel"
                        Layout.fillWidth:true;implicitHeight:topologyLayout.implicitHeight+20;color:page.theme.recessed
                        ColumnLayout{
                            id:topologyLayout
                            anchors.fill:parent;anchors.margins:10;anchors.leftMargin:14;anchors.rightMargin:14;spacing:9
                            RowLayout {
                                id:topologyHeading
                                Layout.fillWidth:true;spacing:8
                                Glyph {name:"topology";size:16;color:page.theme.accentInk}
                                Txt {text:"工艺拓扑";font.weight:Font.DemiBold}
                                Small {visible:topologyHeading.width>=500;text:"拖动卡片排序";font.pixelSize:12}
                                Item {Layout.fillWidth:true}
                                TopologyBinding {theme:page.theme;label:"已绑定";bound:true}
                                TopologyBinding {theme:page.theme;label:"未绑定（可选）";bound:false}
                                TopologyBinding {theme:page.theme;label:"失效";bound:false;invalid:true;visible:topologyHeading.width>=410}
                                Rectangle {visible:topologyHeading.width>=410;implicitWidth:1;implicitHeight:12;color:page.theme.line}
                                Small {visible:topologyHeading.width>=410;text:"静态预览";font.pixelSize:11}
                            }
                            AbstractButton{
                                id:whole;objectName:"lineGeneral";Layout.fillWidth:true;implicitHeight:40;hoverEnabled:true
                                readonly property bool chosen:!page.station
                                readonly property string master:page.schema.deviceName(page.active.masterDeviceId)||"不绑定"
                                Accessible.name:"整线 "+page.active.name
                                Accessible.description:"线主控 "+master+"，"+page.active.params.length+" 个可下发参数，"+page.active.rules.length+" 条产线报警规则"
                                onClicked:page.selectedStationId=""
                                background:Rectangle {
                                    radius:page.theme.buttonRadius
                                    color:whole.chosen?Qt.tint(page.theme.surface,Qt.alpha(page.theme.accent,.095))
                                                      :whole.hovered?page.theme.elevated:page.theme.surface
                                    border.color:whole.visualFocus || whole.chosen?page.theme.accentInk:whole.hovered?page.theme.borderStrong:page.theme.line
                                    Behavior on color {enabled:page.theme.motionEnabled;ColorAnimation {duration:page.theme.feedbackDuration}}
                                }
                                contentItem:RowLayout{
                                    anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:10;spacing:8
                                    Rectangle {
                                        implicitWidth:36;implicitHeight:20;radius:4
                                        color:whole.chosen?page.theme.accentSoft:page.theme.elevated
                                        border.color:whole.chosen?Qt.alpha(page.theme.accentInk,.45):page.theme.line
                                        Small{anchors.centerIn:parent;text:"整线";font.pixelSize:11;color:whole.chosen?page.theme.accentInk:page.theme.muted}
                                    }
                                    Txt{Layout.maximumWidth:whole.width*.30;text:page.active.name;font.weight:Font.DemiBold}
                                    Rectangle{implicitWidth:1;implicitHeight:14;color:page.theme.line}
                                    Small{Layout.fillWidth:true;Layout.minimumWidth:0;text:"线主控 "+whole.master;font.pixelSize:12}
                                    Small{visible:whole.width>=345;text:page.active.params.length+" 个可下发参数";font.pixelSize:12}
                                    Small{visible:whole.width>=590;text:page.active.rules.length+" 条产线报警规则";font.pixelSize:12;color:page.active.rules.length?page.theme.red:page.theme.muted}
                                    Glyph{name:"right";size:14;color:whole.hovered || whole.chosen?page.theme.accentInk:page.theme.muted}
                                }
                            }
                            LineTopology{id:topo;page:page;Layout.fillWidth:true}
                        }
                    }
                    Sep{}
                    Flickable{
                        id:inspector;objectName:"lineProperties";Layout.fillWidth:true;Layout.fillHeight:true;clip:true;contentWidth:width;contentHeight:panels.implicitHeight+24;boundsBehavior:Flickable.StopAtBounds
                        ScrollBar.vertical:ScrollBar{z:2;policy:size<1?ScrollBar.AlwaysOn:ScrollBar.AlwaysOff}
                        ScrollEdgeHints{viewport:inspector;shade:page.theme.surface}
                        FocusReveal{viewport:inspector}
                        LineRules { id: rules; objectName: "lineAlarmPane"; page: page }
                        GridLayout {
                            id: panels
                            objectName: "lineInspectorPanels"
                            x: 12; y: 12; width: parent.width - 24
                            columns: width >= 850 ? 2 : 1
                            columnSpacing: 14; rowSpacing: 14
                            readonly property bool splitLine: columns === 2 && !page.station
                            readonly property real available: width - columnSpacing
                            // Keep the source and unit visible together when the KPI column fits a full row.
                            readonly property real kpiRowWidth: kpis.singleRowWidth + 2 * kpiSection.inset
                            readonly property real leftWidth: columns === 1 ? width : page.station ? available * .52
                                : Math.max(406, Math.min(available * .43, available - kpiRowWidth))

                            ColumnLayout {
                                Layout.fillWidth: true; Layout.minimumWidth: 0
                                Layout.fillHeight: false
                                Layout.preferredWidth: panels.leftWidth
                                Layout.alignment: Qt.AlignTop
                                spacing: panels.rowSpacing
                                LineProperties { id: properties; objectName: "lineControlPane"; page: page; Layout.fillWidth: true; Layout.minimumWidth: 0 }
                                LayoutItemProxy { target: rules; visible: panels.splitLine; Layout.fillWidth: true; Layout.minimumWidth: 0 }
                            }
                            LineSection {
                                id: kpiSection
                                objectName: "lineKpisSection"
                                theme: page.theme
                                visible: !page.station
                                Layout.preferredWidth: panels.splitLine ? panels.available - panels.leftWidth : panels.width
                                Layout.alignment: Qt.AlignTop
                                LineKpis { id: kpis; Layout.fillWidth: true; page: page }
                            }
                            LayoutItemProxy {
                                target: rules; visible: !panels.splitLine
                                Layout.fillWidth: true; Layout.minimumWidth: 0
                                Layout.preferredWidth: panels.columns === 2 ? panels.available - panels.leftWidth : panels.width
                                Layout.alignment: Qt.AlignTop
                            }
                        }
                    }
                    Sep{}
                    RowLayout{
                        Layout.fillWidth:true;Layout.preferredHeight:50;Layout.leftMargin:13;Layout.rightMargin:13;spacing:7
                        Small{Layout.fillWidth:true;Layout.minimumWidth:0;text:page.hasDrafts?page.draftCount+" 条产线未保存":"无待保存修改";color:page.hasDrafts?page.theme.amber:page.theme.muted}
                        Act{visible:!!page.station;text:"删除工站";danger:true;onClicked:page.showPopup("removeStation")}
                        Act{objectName:"lineRevert";text:"还原本线";enabled:page.dirty;onClicked:{page.revert(false);page.notify("已还原「"+page.saved.name+"」")}}
                        Act{objectName:"lineRevertAll";text:"还原全部";visible:page.otherDrafts;onClicked:page.showPopup("revertAll")}
                        Act{objectName:"lineSave";text:page.otherDrafts?"保存全部 ("+page.draftCount+")":"保存配置";primary:true;enabled:page.hasDrafts;onClicked:page.save()}
                    }
                }
            }
        }
    }
    Dialogs.FileDialog{
        id:exporter;title:"导出产线配置";fileMode:Dialogs.FileDialog.SaveFile;defaultSuffix:"json";nameFilters:["JSON 配置 (*.json)"]
        onAccepted:{try{const err=page.webExport?page.fileStore.writeText(selectedFile,JSON.stringify(Exchange.exportLines(page.lines),null,2)):page.fileStore.exportLines(selectedFile,page.lines);page.notify(err||"已导出产线配置")}catch(e){page.notify(e.message)}}
    }
    Dialogs.FileDialog{
        id:importer;title:"导入产线配置";fileMode:Dialogs.FileDialog.OpenFile;nameFilters:["JSON 配置 (*.json)"]
        onAccepted:{const result=page.fileStore.importLines(selectedFile);if(result.error){page.notify(result.error);return}
            try{page.mergeLines(JSON.parse(JSON.stringify(result.lines)))}catch(e){page.notify(e.message||String(e))}}
    }
    WorkbenchDialog{ theme:page.theme;
        id:modal;objectName:"lineDialog";parent:Overlay.overlay;anchors.centerIn:parent;modal:true;focus:true;padding:16;width:Math.min(500,parent?parent.width-28:500)
        property var pendingDrafts:null
        onClosed:pendingDrafts=null
        onAboutToShow:if(newName.visible){newName.forceActiveFocus();newName.selectAll()}
        background:Rectangle{color:page.theme.surface;radius:8;border.color:page.theme.borderStrong}
        contentItem:ColumnLayout{
            spacing:12
            Txt{font.pixelSize:16;font.weight:Font.DemiBold;text:({new:"新建产线",station:"添加工站",delete:"删除产线",removeStation:"删除工站",import:"导入产线 JSON",export:"导出产线 JSON",revertAll:"还原全部产线草稿？"})[page.popupMode]||""}
            Small {
                visible:page.popupMode==="revertAll";Layout.fillWidth:true;wrapMode:Text.WrapAnywhere
                textFormat:Text.PlainText;maximumLineCount:5
                text:{
                    const names=Object.values(modal.pendingDrafts||{}).map(d=>d.name||"未命名产线")
                    return "将丢弃 "+names.length+" 条产线的未保存修改，无法撤销。\n"+names.slice(0,5).join("、")+(names.length>5?"…":"")
                }
            }
            Small{visible:page.popupMode==="delete" || page.popupMode==="removeStation";text:page.popupMode==="delete"?"确认删除「"+page.active.name+"」及其配置？":"从当前产线移除「"+(page.station?.name||"")+"」？"}
            Field{id:newName;objectName:"lineNewName";visible:page.popupMode==="new";Layout.fillWidth:true;onAccepted:page.accept()}
            LineChoice {id:addDevice;objectName:"lineAddDevice";visible:page.popupMode==="station";theme:page.theme;Layout.fillWidth:true
                chosen:page.addRoute;placeholder:"选择设备";options:page.schema.deviceOptions().filter(o=>page.schema.availableDevices(page.active,"","","").some(d=>d.id===o.key))
                onPicked:key=>page.addRoute=key}
            Small{visible:page.popupMode==="station" && !addDevice.options.length;text:"没有可加入的设备，请先到设备管理添加。"}
            LineChoice {visible:page.popupMode==="station" && !!page.station;objectName:"lineInsertPosition";theme:page.theme;Layout.fillWidth:true;optional:false
                chosen:page.addPosition;options:page.schema.options([["end","末尾"],["before","选中工站之前"],["after","选中工站之后"]]);onPicked:key=>page.addPosition=key}
            ScrollView{visible:page.popupMode==="export" || page.popupMode==="import";Layout.fillWidth:true;Layout.preferredHeight:Math.min(230,modal.parent.height-160)
                TextArea{id:transfer;readOnly:page.popupMode==="export";selectByMouse:true;wrapMode:TextEdit.WrapAnywhere;color:page.theme.ink;font.family:page.theme.mono}
            }
            Small{visible:!!page.problem;text:page.problem;color:page.theme.red;wrapMode:Text.Wrap;Layout.fillWidth:true}
            RowLayout{
                Layout.alignment:Qt.AlignRight
                Act{text:page.popupMode==="export"?"关闭":"取消";onClicked:modal.close()}
                Act{objectName:"lineAccept";visible:page.popupMode!=="export";enabled:page.popupMode!=="station" || !!page.addRoute;text:page.popupMode==="revertAll"?"还原全部":"确定";danger:page.popupMode==="delete" || page.popupMode==="removeStation" || page.popupMode==="revertAll";primary:!danger;onClicked:page.accept()}
            }
        }
    }
}
