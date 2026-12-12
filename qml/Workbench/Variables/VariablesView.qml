pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Templates
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/TemplateCatalog.js" as Catalog

Item {
    id:view
    required property var theme
    property var fileStore:null
    property int deviceIndex:-1
    property bool canReturnToSolo:false
    property string returnContextLabel:""
    signal returnToSolo()
    signal returnToContext()
    function focusSearch() { table.focusSearch() }
    property var devices:[]
    property var templateRecords:[]
    readonly property var templateList:Catalog.normalize(templateRecords)
    property string chosenTemplateId:""
    function openTemplate(id){if(id)chosenTemplateId=id;templateApply.showFor(id||chosenTemplateId,deviceIndex)}
    function selectRouteTemplate(){chosenTemplateId=deviceIndex>=0?store?.scopeRows(deviceIndex,"").find(r=>r.templateId)?.templateId||"":""}
    onTemplateRecordsChanged:if(templateApply && templateApply.visible)templateApply.close()
    property var runtime:null
    readonly property var variableRows:store.rows
    readonly property var configuredRows:store.layout.all
    readonly property var rowPositions:store.layout.positions
    readonly property int readingRevision:store.readingRevision
    function rowFor(key){return store.lookup(key)}
    signal configurationChanged()
    function exportConfig(){return configuredRows.map(row=>store.configOf(row))}
    function loadConfig(rows){
        if(rawPopup.visible)rawPopup.close()
        live.reset();inspector.clearDrafts();store.load(rows)
        selectedKey="";rawKey="";table.query="";selectRouteTemplate()
    }
    function removeDeviceAt(index,removeVariables=true){
        if(index<0 || index>=devices.length)return
        const id=devices[index].id
        if(rawPopup.visible && store.lookup(rawKey)?.device===index)rawPopup.close()
        live.linkState(id,"offline")
        store.replaceRows(store.rows.filter(r=>!removeVariables || r.device!==index).map(r=>{
            if(r.device===index)return Object.assign({},r,store.emptyReading(),{device:-2,deviceId:id,orphan:true})
            return r.device>index?Object.assign({},r,{device:r.device-1}):r
        }))
        configurationChanged()
    }
    onDevicesChanged: if(store && live){store.remapDevices(devices);live.invalidate()}
    property string selectedKey:""
    property string rawKey:""
    property bool remoteCapture:false
    property var remoteTraffic:({bytes:0,text:"",hex:"",feedback:"",error:false})
    property string deleteKey:""
    property string deleteLabel:""
    property string detachDeviceId:""
    property string clearOrphanId:""
    property string orphanRoute:""
    property string filterMode:"all"
    readonly property int rowCount:configuredRows.length
    readonly property var currentRows:store.scopeRows(deviceIndex,orphanRoute)
    readonly property var visibleRows:store.filterRows(deviceIndex,orphanRoute,filterMode,table.query.trim().toLowerCase())
    readonly property string currentKey:(visibleRows.find(r=>r.key===selectedKey)||visibleRows[0])?.key||""
    // O(1) single-item snapshot tied to coalesced 30 Hz readingRevision so VarInspector updates smoothly.
    readonly property var current: {
        void store.readingRevision
        const row = store.lookup(currentKey)
        return row ? Object.assign({}, row) : null
    }
    readonly property var rails: {
        var ids=[{index:-1,route:""}]
        for(var n=0;n<devices.length;n++)ids.push({index:n,route:devices[n].id})
        for(const route of store.layout.orphans.keys())ids.push({index:-2,route:route})
        return ids
    }
    readonly property bool compact:width<985
    readonly property bool floating:width<865
    readonly property bool narrowRoutes: width < 760
    function chooseRoute(row) {
        if (row.index === -2) { orphanRoute = row.route; table.query = ""; selectedKey = "" }
        deviceChosen(row.index)
    }
    property bool revealDetails:false
    signal notify(string message)
    signal logged(string message, string level)
    signal deviceChosen(int index)
    signal manageDevices()
    VarWorkingSet {
        id:store; objectName:"variableStore"; devices:view.devices
        onConfigurationChanged:{live.invalidate();view.configurationChanged()}
    }
    VarLiveSession {
        id:live; store:store; devices:view.devices; runtime:view.runtime
        onNotice:message=>view.notify(message)
        onLogged:(message,level)=>view.logged(message,level)
        onTerminalState:function(active,pending,message,failed){
            if(view.remoteCapture){view.remoteTraffic.feedback=message;view.remoteTraffic.error=failed;if(!active&&!pending)view.remoteCapture=false;return}
            rawPopup.sending=false;if(active)rawPopup.receivedBytes=0;rawPopup.running=active;rawPopup.pending=pending;rawPopup.feedback=message;rawPopup.invalid=failed
        }
        onTerminalFrame:(text,hex)=>view.rawDisplay(text,hex)
        onTerminalPreview:(text,hex)=>view.rawDisplay(text,hex)
        onTerminalBytes:count=>{if(view.remoteCapture)view.remoteTraffic.bytes+=count;else rawPopup.receivedBytes+=count}
        onTerminalSent:function(count,error){const msg=error||("已发送 "+count+" 字节")
            if(view.remoteCapture){view.remoteTraffic.feedback=msg;view.remoteTraffic.error=!!error;return}
            rawPopup.sending=false;rawPopup.invalid=!!error;rawPopup.feedback=msg
        }
    }
    function rawDisplay(text,hex){if(remoteCapture){remoteTraffic.text=text;remoteTraffic.hex=hex}else rawPopup.presentFrame(text,hex)}
    readonly property var deviceChoices:{
        const names=new Map()
        for(const d of devices)names.set(d.name,(names.get(d.name)||0)+1)
        return devices.map(d=>Object.assign({},d,{label:names.get(d.name)>1?d.name+" · "+d.id:d.name}))
    }
    function nameOf(index,missingRoute=""){return index===-1?"全部设备":index===-2?(missingRoute||orphanRoute||"未绑定设备"):deviceChoices[index]?.label||""}
    function remoteRead(key,receipt){
        const row=store.lookup(key)
        if(!row||!isOnline(row.device)||row.kind==="自由协议"||row.access==="WO")return false
        return live.request(row,"read","",true,0,receipt)
    }
    function remoteRawState(){return Object.assign({active:!!live.terminal,key:live.terminal?.key||"",token:live.terminal?.token||"",phase:live.terminal?.phase||""},remoteTraffic)}
    function remoteClearRaw(){if(remoteCapture && live.terminal){runtime.clearRawDisplay(live.terminal.id,live.terminal.token);remoteTraffic.bytes=0;remoteTraffic.text="";remoteTraffic.hex=""}}
    function previewImport(text,mode,route) {
        const p=tools.planImport(text,mode,route)
        return p.error?{error:p.error}:{records:p.rows.map(r=>store.configOf(r)),added:p.added,removed:p.removed,skipped:p.skipped}
    }
    function remoteStartRaw(key){
        const row=store.lookup(key)
        if(!row||row.kind!=="自由协议"||live.terminal)return false
        remoteCapture=true;remoteTraffic={bytes:0,text:"",hex:"",feedback:"",error:false}
        if(live.beginRaw(row))return true
        remoteCapture=false;return false
    }
    function remoteStopRaw(){live.endRaw()}
    function remoteTemplate(templateId,deviceId,chosen){
        const component=Qt.createComponent("ApplyTemplate.qml")
        const preview=component.createObject(view,{theme:theme,store:store,devices:devices,records:templateRecords})
        if(!preview)return {error:"无法加载模板预览"}
        try{
            preview.templateId=templateId;preview.deviceId=deviceId;preview.rebuild()
            if(preview.error||!preview.chosenDevice||!preview.template)return {error:preview.error||"请选择有效模板及设备"}
            if(chosen===undefined)return {obsolete:preview.obsoleteKeys.length,slots:preview.edits.map(x=>({id:x.id,name:x.name,address:x.address,ownerName:x.ownerName,include:x.include,status:x.status,conflict:x.conflict}))}
            if(!Array.isArray(chosen))return {error:"请重新预览模板"}
            const edits=new Map(chosen.map(x=>[x.id,x]))
            preview.edits=preview.edits.map(x=>Object.assign({},x,{include:edits.has(x.id),address:String(edits.get(x.id)?.address??x.address)}))
            preview.confirm()
            return preview.error?{error:preview.error}:{ok:true,message:"模板已应用"}
        }finally{preview.destroy()}
    }
    function remoteSendRaw(value,hex){
        if(live.terminal?.phase!=="active"||typeof value!=="string")return false
        const row=store.lookup(live.terminal.key)
        if(!value.length && !row?.txStart && !row?.txEnd)return false
        live.sendRaw(value,hex);return true
    }
    function acceptsRemoteRow(v){
        return v && typeof v.name==="string" && v.name.trim() && store.kinds.includes(v.kind)
            && (v.kind==="自由协议"?v.access==="RAW":typeof v.address==="string"&&(v.address.trim()||v.templateId)&&["RW","RO","WO"].includes(v.access))
    }
    function remoteConfigure(records){
        const rows=records.map(v=>{
            const old=store.lookup(v.key), owner=store.indexFor(v.deviceId)
            const prior=old ? store.configOf(old) : null
            const keep=prior && ["deviceId","address","kind","decimals","byteLength","access"].every(k=>v[k]===prior[k])
            return Object.assign({},keep?old:store.emptyReading(),store.configOf(v),{device:owner,key:v.key})
        })
        store.replaceRows(rows);store.configurationChanged()
    }
    function detailOf(index){
        if(index===-1){
            const missing=store.layout.orphans.size
            return missing?"含 "+missing+" 个残留路由":"全部配置设备"
        }
        if(index===-2)return "设备已删除"
        var d=devices[index];return d?(d.protocol||"")+" · "+(d.endpoint||""):""
    }
    function isOnline(index){return index>=0&&!!devices[index]&&devices[index].online}
    function addVariable(){
        if(!devices.length){notify("请先在设备管理中添加设备");return}
        var idx=deviceIndex>=0?deviceIndex:current&&current.device>=0?current.device:0
        editor.showFor(null,!store.hasRaw(idx),idx)
    }
    function batchRead(){
        var list=visibleRows.filter(r=>r.kind!=="自由协议"&&r.access!=="WO")
        var accepted=0
        for(const row of list)if(live.request(row,"read","",true))accepted++
        notify("批量读取已受理 "+accepted+"/"+list.length+" 条")
    }
    function selectRow(key){selectedKey=key;if(floating)revealDetails=true}
    function readSelected(){
        if(!current||!isOnline(current.device)||current.access==="WO")return
        live.request(current,"read","",false)
    }
    function writeSelected(input){
        if(!current)return false
        return requestWrite(current.key,input)
    }
    function requestWrite(key,input){return requestCommand(key,input,0)}
    function requestMesWrite(key,input,pulseMs,receipt){
        return requestCommand(key,input,pulseMs,receipt)
    }
    function requestCommand(key,input,pulseMs,receipt){
        var target=store.lookup(key)
        if(!target || !isOnline(target.device) || target.access==="RO" || target.kind==="自由协议"){
            notify("设备离线、点位不存在或变量不允许写入");return false
        }
        var result=store.formatInput(target.kind,String(input),target.decimals)
        if(result.error){if(current?.key===key)inspector.showError(result.error);notify(result.error);return false}
        inspector.showError("")
        return live.request(target,"write",result.value,!!receipt,Math.max(0,Number(pulseMs)||0),receipt)
    }
    function openRaw(key){
        var row=store.lookup(key || (current?current.key:""))
        if(!row||row.kind!=="自由协议")return
        selectedKey=row.key;rawKey=row.key;rawPopup.route=row.deviceId
        rawPopup.showFor(nameOf(row.device),row.name,row.rxStart,row.rxEnd,row.txStart,row.txEnd,row.value,row)
    }
    function askRemove(){
        if(!current||current.templateName||current.templateId)return
        deleteKey=current.key;deleteLabel=nameOf(current.device)+" · "+current.name+(current.address?" / "+current.address:"")
        confirmDelete.open()
    }
    onDeviceIndexChanged:{ if(table)table.query="";selectedKey="";revealDetails=false;selectRouteTemplate() }
    component Label:Text{textFormat:Text.PlainText;font.family:view.theme.font;font.pixelSize:12;color:view.theme.muted;elide:Text.ElideRight}
    component Pane: Rectangle {color:view.theme.workspacePanel;border.color:view.theme.line;radius:9;clip:true}

    ColumnLayout {
        anchors.fill:parent;spacing:0
        RowLayout {
            visible: view.canReturnToSolo || view.returnContextLabel !== ""
            Layout.fillWidth: true; Layout.leftMargin: 15; Layout.rightMargin: 15; Layout.topMargin: 6; spacing: 8
            VarAction {
                objectName: "returnToSolo"
                visible: view.canReturnToSolo
                theme: view.theme
                text: "← 返回离散设备配置"
                onClicked: view.returnToSolo()
            }
            VarAction {
                objectName: "returnToCaller"
                visible: !view.canReturnToSolo && view.returnContextLabel !== ""
                theme: view.theme
                primary: true
                text: "← " + view.returnContextLabel
                onClicked: view.returnToContext()
            }
            Item { Layout.fillWidth: true }
        }
        Rectangle {
            Layout.fillWidth:true;Layout.preferredHeight:50;color:view.theme.surface
            Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:view.theme.line}
            ActionStrip {
                anchors.fill:parent;anchors.leftMargin:15;anchors.rightMargin:15;spacing:7
                Label{text:"变量配置";font.pixelSize:15;font.weight:Font.Bold;color:view.theme.ink;Layout.rightMargin:3}
                WorkbenchComboBox {
                    objectName:"compactRoutePicker";theme:view.theme;visible:view.narrowRoutes
                    Accessible.name:"选择设备";Layout.preferredWidth:130
                    model:view.rails.map(r=>view.nameOf(r.index,r.route))
                    currentIndex:view.rails.findIndex(r=>r.index===view.deviceIndex && (r.index!==-2 || r.route===view.orphanRoute))
                    onActivated:index=>view.chooseRoute(view.rails[index])
                }
                VarAction {theme:view.theme;visible:view.narrowRoutes;text:"管理设备";onClicked:view.manageDevices()}
                VarAction{theme:view.theme;primary:true;text:"批量读取";onClicked:view.batchRead()}
                VarAction{theme:view.theme;text:"批量改地址";onClicked:tools.openMode("rewrite")}
                VarAction{theme:view.theme;text:"导出 JSON";onClicked:tools.openMode("export")}
                VarAction{theme:view.theme;text:"导入 JSON";onClicked:tools.openMode("import")}
                LineChoice{
                    id:templatePicker;visible:view.width>985;theme:view.theme
                    Layout.preferredWidth:view.width>1100?164:140;Layout.preferredHeight:32
                    placeholder:"选择寄存器模板";options:view.templateList.map(t=>({key:t.id,label:t.name}))
                    chosen:view.templateList.some(t=>t.id===view.chosenTemplateId)?view.chosenTemplateId:""
                    onPicked:key=>view.chosenTemplateId=key
                }
                VarAction{objectName:"variableTemplateApply";theme:view.theme;text:view.chosenTemplateId?"重新同步模板":"应用模板";onClicked:view.openTemplate("")}
                VarAction{theme:view.theme;text:"清理残留路由";visible:view.deviceIndex===-2&&!!view.orphanRoute;onClicked:{
                    view.clearOrphanId=view.orphanRoute
                    view.deleteLabel=view.clearOrphanId+" · 将删除 "+store.rows.filter(r=>r.device===-2&&r.deviceId===view.clearOrphanId).length+" 条无所属设备的变量"
                    confirmDelete.open()
                }}
                VarAction{theme:view.theme;text:"解除模板";visible:view.deviceIndex>=0 && view.currentRows.some(r=>r.templateId||r.templateName);onClicked:{
                    view.detachDeviceId=view.devices[view.deviceIndex].id
                    view.deleteLabel=view.nameOf(view.deviceIndex)+" · 将删除 "+view.currentRows.filter(r=>r.templateId||r.templateName).length+" 条模板变量"
                    confirmDelete.open()
                }}
                Item{Layout.fillWidth:true}
                Label{text:table.visibleCount+" 个变量";font.pixelSize:11}
            }
        }
        RowLayout {
            id:panes;Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:14;spacing:14
            Pane {
                visible:!view.narrowRoutes
                Layout.preferredWidth:view.compact?154:216;Layout.fillHeight:true
                ColumnLayout {
                    anchors.fill:parent;anchors.margins:1;spacing:0
                    Rectangle {
                        Layout.fillWidth:true;Layout.preferredHeight:39;color:view.theme.elevated
                        RowLayout {anchors.fill:parent;anchors.leftMargin:13;anchors.rightMargin:14
                            Label{text:"设备列表";color:view.theme.ink;Layout.fillWidth:true}
                            Label{text:view.rails.length-1;font.family:view.theme.mono;font.weight:Font.DemiBold}
                        }
                    }
                    ListView {
                        id:routes;Layout.fillWidth:true;Layout.fillHeight:true;clip:true;model:view.rails;boundsBehavior:Flickable.StopAtBounds
                        ScrollBar.vertical:ScrollBar{policy:ScrollBar.AsNeeded}
                        delegate: Button {
                            id:deviceButton;required property var modelData
                            property int routeIndex:modelData.index
                            property string title:routeIndex===-2?(modelData.route||"未绑定设备"):view.nameOf(routeIndex)
                            property bool chosen:view.deviceIndex===routeIndex && (routeIndex!==-2 || view.orphanRoute===modelData.route)
                            width:routes.width;height:57;leftPadding:14;rightPadding:14;topPadding:7;bottomPadding:6;flat:true;hoverEnabled:true
                            Accessible.name:title
                            background:Rectangle {
                                color:deviceButton.chosen?view.theme.accentSoft:deviceButton.hovered?view.theme.elevated:view.theme.surface
                                Rectangle{visible:deviceButton.chosen;width:3;height:parent.height;color:view.theme.accent}
                                Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:view.theme.line;opacity:.74}
                            }
                            contentItem:RowLayout {
                                spacing:8
                                Rectangle{Layout.preferredWidth:8;Layout.preferredHeight:8;Layout.alignment:Qt.AlignTop;Layout.topMargin:8;radius:4;color:deviceButton.routeIndex===-2?view.theme.amber:deviceButton.routeIndex===-1||view.isOnline(deviceButton.routeIndex)?view.theme.green:view.theme.muted}
                                ColumnLayout {
                                    Layout.fillWidth:true;spacing:2
                                    RowLayout{Layout.fillWidth:true;spacing:3
                                        Label{text:deviceButton.title;Layout.fillWidth:true;color:view.theme.ink;font.pixelSize:13;font.weight:Font.DemiBold;elide:Text.ElideRight}
                                        Rectangle{visible:deviceButton.routeIndex===-2;Layout.preferredWidth:31;Layout.preferredHeight:17;radius:3;color:Qt.alpha(view.theme.amber,.14);border.color:Qt.alpha(view.theme.amber,.45);Label{anchors.centerIn:parent;text:"残留";color:view.theme.amber;font.pixelSize:10}}
                                        Label{text:store.scopeRows(deviceButton.routeIndex,deviceButton.modelData.route).length;font.family:view.theme.mono;font.pixelSize:11}
                                    }
                                    Label{text:view.detailOf(deviceButton.routeIndex);font.family:view.theme.mono;font.pixelSize:11;Layout.fillWidth:true}
                                }
                            }
                            onClicked:view.chooseRoute(modelData)
                        }
                    }
                    Rectangle {
                        Layout.fillWidth:true;Layout.preferredHeight:55;color:view.theme.elevated
                        Rectangle{width:parent.width;height:1;color:view.theme.line}
                        RowLayout {anchors.fill:parent;anchors.leftMargin:13;anchors.rightMargin:9;spacing:6
                            VarAction{theme:view.theme;text:"管理设备 →";pad:7;implicitHeight:27;font.pixelSize:11;onClicked:view.manageDevices()}
                            Label{visible:!view.compact;Layout.fillWidth:true;text:"现场点表";font.family:view.theme.mono;font.pixelSize:10;wrapMode:Text.WrapAnywhere;maximumLineCount:2}
                        }
                    }
                }
            }
            VarTable {
                id:table;Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumWidth:200
                theme:view.theme;rows:view.visibleRows;pointStore:store;deviceFilter:view.deviceIndex;orphanDeviceId:view.orphanRoute;selectedKey:view.currentKey;allDevices:view.deviceIndex===-1
                scopeName:view.nameOf(view.deviceIndex);scopeHint:(view.devices[view.deviceIndex]?"站 "+view.devices[view.deviceIndex].station+" · "+view.devices[view.deviceIndex].order+" · ":"")+view.currentRows.length+" 变量 · "+view.currentRows.filter(r=>r.poll).length+" 轮询";filter:view.filterMode;routeLabel:view.nameOf
                onSelectRow:key=>view.selectRow(key)
                onTogglePoll:function(key){var r=store.lookup(key);if(r)store.updateConfig(key,{poll:!r.poll})}
                onOpenRaw:key=>view.openRaw(key)
                onAddRequested:view.addVariable()
                onChangeFilter:filter=>{view.filterMode=filter}
            }
            Item{visible:!view.floating;Layout.preferredWidth:view.compact?239:Math.min(304,Math.max(281,view.width*.249));Layout.fillHeight:true}
        }
    }
    Rectangle {
        visible:view.floating&&view.revealDetails;anchors.fill:parent;color:"#55212D41"
        MouseArea{anchors.fill:parent;onClicked:view.revealDetails=false}
    }
    VarInspector {
        id:inspector;objectName:"variableInspector";theme:view.theme;anchors.right:parent.right;anchors.rightMargin:14;y:64;height:parent.height-78
        width:view.floating?Math.min(304,view.width*.72):view.compact?239:Math.min(304,Math.max(281,view.width*.249))
        visible:!view.floating||view.revealDetails;canDismiss:view.floating;entry:view.current;online:view.current?view.isOnline(view.current.device):false;deviceName:view.current?view.nameOf(view.current.device):"";byteLength:view.current?(store.byteCount(view.current.kind)||(['String','Hex'].includes(view.current.kind)?view.current.byteLength||2:0)):0
        onDismiss:view.revealDetails=false
        onReadRequested:view.readSelected()
        onWriteRequested:value=>view.writeSelected(value)
        onRawRequested:view.openRaw()
        onRemoveRequested:view.askRemove()
        onEditRequested:if(view.current)editor.showFor(view.current,!store.hasRaw(view.current.device,view.current.key),view.current.device)
    }
    VarEditor {
        id:editor;objectName:"variableEditor";theme:view.theme;deviceChoices:view.deviceChoices;runtime:view.runtime
        availability:function(index,key){return !store.hasRaw(index,key)}
        onSubmitted:function(fields){
            var target=fields.device
            if(fields.kind==="自由协议"&&store.hasRaw(target,fields.key)){view.notify("该设备已存在自由协议变量");return}
            if(view.deviceIndex!==-1&&view.deviceIndex!==target)view.deviceChosen(target)
            if(view.filterMode!=="all")view.filterMode="all"
            table.query="";view.selectedKey=store.save(target,fields)
            view.notify(fields.key?"已更新变量":"已添加变量")
        }
    }
    RawPreview {
        id:rawPopup;objectName:"rawTerminal";theme:view.theme
        scopeDescription:{const row=store.lookup(view.rawKey),d=row?view.devices[row.device]:null
            return d && (d.transport==="serial" || (!d.transport && /^(COM\d+\b|\/dev\/)/i.test(d.endpoint)))?"收发期间，同一串口上所有设备的常规读写暂停。":"收发期间，该设备的常规读写暂停。"}
        onClearRequested:if(live.terminal && typeof view.runtime?.clearRawDisplay==="function")view.runtime.clearRawDisplay(live.terminal.id,live.terminal.token)
        linkOnline:{const r=store.lookup(view.rawKey);return !!r && view.isOnline(r.device)}
        onStartRequested:{if(!live.beginRaw(store.lookup(view.rawKey))){rawPopup.feedback="通道未就绪";rawPopup.invalid=true}}
        onStopRequested:live.endRaw()
        onSendRequested:(payload,hex)=>live.sendRaw(payload,hex)
        onOptionsEdited:function(changes){const row=store.lookup(view.rawKey);if(row?.kind==="自由协议"&&row.deviceId===route)store.updateConfig(row.key,changes)}
    }
    ApplyTemplate {
        id:templateApply;objectName:"applyTemplateDialog";theme:view.theme;store:store;devices:view.devices;records:view.templateRecords
        onApplied:(index,message)=>{view.chosenTemplateId=templateId;view.deviceChosen(index);view.notify(message)}
    }
    VarBulkPanel {id:tools;objectName:"variableBulkTools";theme:view.theme;fileStore:view.fileStore;store:store;devices:view.deviceChoices;selectedRoute:view.devices[view.deviceIndex]?.id||(view.deviceIndex===-2?view.orphanRoute:"");onNotify:message=>view.notify(message)}
    WorkbenchPopup {
        theme: view.theme
        id:confirmDelete;objectName:"deleteConfirmation";modal:true;focus:true;padding:20;closePolicy:Popup.CloseOnEscape;parent:Overlay.overlay;anchors.centerIn:parent
        width:Math.min(380,parent?parent.width-24:380);height:deleteBody.implicitHeight+40
        background:Rectangle{color:view.theme.surface;border.color:view.theme.line;radius:9}
        scrimColor: "#88090E17"
        onAboutToShow:cancelDelete.forceActiveFocus()
        onClosed:{view.detachDeviceId="";view.clearOrphanId=""}
        contentItem:ColumnLayout{id:deleteBody;spacing:12
            Label{text:view.clearOrphanId?"清理残留路由？":view.detachDeviceId?"解除设备模板？":"删除变量？";color:view.theme.ink;font.weight:Font.DemiBold;font.pixelSize:18}
            Label{text:view.deleteLabel;Layout.fillWidth:true;wrapMode:Text.Wrap}
            RowLayout{Layout.fillWidth:true;Item{Layout.fillWidth:true}
                VarAction{id:cancelDelete;objectName:"cancelDeleteVariable";theme:view.theme;text:"取消";onClicked:confirmDelete.close()}
                VarAction{objectName:"confirmDeleteVariable";theme:view.theme;danger:true;text:"确认删除";onClicked:{
                    if(view.clearOrphanId){store.replaceRows(store.rows.filter(r=>r.device!==-2||r.deviceId!==view.clearOrphanId));store.configurationChanged();view.deviceChosen(-1);view.notify("已清理残留路由")}
                    else if(view.detachDeviceId){const count=store.detachTemplate(view.detachDeviceId);view.chosenTemplateId="";view.notify("已解除模板 · 删除 "+count+" 条模板变量")}
                    else {store.remove(view.deleteKey);view.notify("已删除变量")}
                    confirmDelete.close()
                }}
            }
        }
    }
}
