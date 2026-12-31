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
    property bool canConfigure:true
    property bool canOperate:true
    property string actor:""
    function clearUserInput(){inspector.clearDrafts();revealDetails=false;table.query=""}
    required property var theme
    property var fileStore:null
    property int deviceIndex:-1
    property bool canReturnToSolo:false
    property string returnContextLabel:""
    signal returnToSolo()
    signal returnToContext()
    function focusSearch() { table.focusSearch() }
    function locatePoint(key) {
        filterMode="all"
        table.query=""
        selectRow(key)
        Qt.callLater(function(){if(view.selectedKey===key)table.locatePoint(key)})
    }
    // Only the project session owns the polling plan. An inline default workspace
    // would publish an empty plan when this view finishes loading.
    required property VariableWorkspace workspace
    readonly property var devices:workspace.devices
    readonly property int onlineCount:devices.filter(d=>d.online).length
    readonly property var templateRecords:workspace.templateRecords
    readonly property var templateList:Catalog.normalize(templateRecords)
    property string chosenTemplateId:""
    function openTemplate(id){if(!canConfigure)return;if(id)chosenTemplateId=id;templateApply.showFor(id||chosenTemplateId,deviceIndex)}
    function selectRouteTemplate(){chosenTemplateId=deviceIndex>=0?store?.scopeRows(deviceIndex,"").find(r=>r.templateId)?.templateId||"":""}
    onTemplateRecordsChanged:if(templateApply && templateApply.visible)templateApply.close()
    readonly property var runtime:workspace.runtime
    readonly property var variableRows:store.rows
    readonly property var configuredRows:store.layout.all
    readonly property var rowPositions:store.layout.positions
    readonly property int readingRevision:store.readingRevision
    function rowFor(key){return store.lookup(key)}
    readonly property var store:workspace.store
    readonly property var live:workspace.live
    Connections {
        target:view.workspace
        function onValidation(key,message){if(view.current?.key===key)inspector.showError(message)}
        function onReloaded(){
            if(rawPopup.visible)rawPopup.close()
            inspector.clearDrafts();view.selectedKey="";view.rawKey="";table.query="";view.selectRouteTemplate()
        }
    }
    property string selectedKey:""
    property string rawKey:""
    property string deleteKey:""
    property string deleteSnapshot:""
    function rowConfig(row){return row?JSON.stringify(store.configOf(row)):""}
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
    signal deviceChosen(int index)
    signal manageDevices()
    Connections {
        target:view.live
        enabled:!view.workspace.remoteCapture
        function onTerminalState(active,pending,message,failed){
            rawPopup.sending=false;if(active)rawPopup.receivedBytes=0
            rawPopup.running=active;rawPopup.pending=pending;rawPopup.feedback=message;rawPopup.invalid=failed
        }
        function onTerminalFrame(text,hex){rawPopup.presentFrame(text,hex)}
        function onTerminalPreview(text,hex){rawPopup.presentFrame(text,hex)}
        function onTerminalBytes(count){rawPopup.receivedBytes+=count}
        function onTerminalSent(count,error){rawPopup.sending=false;rawPopup.feedback=error||("已发送 "+count+" 字节");rawPopup.invalid=!!error}
    }
    readonly property var deviceChoices:{
        const names=new Map()
        for(const d of devices)names.set(d.name,(names.get(d.name)||0)+1)
        return devices.map(d=>Object.assign({},d,{label:names.get(d.name)>1?d.name+" · "+d.id:d.name}))
    }
    function nameOf(index,missingRoute=""){return index===-1?"全部设备":index===-2?(missingRoute||orphanRoute||"未绑定设备"):deviceChoices[index]?.label||""}
    function routeSummary(device) {
        if(!device)return ""
        const spec=runtime?.protocolOptions?.[device.protocol]
        if(spec?.opcUa)return "OPC UA · "
        if(spec?.direct)return device.order+" · "
        return "站 "+device.station+" · "+device.order+" · "
    }
    function detailOf(index){
        if(index===-1){
            const missing=store.layout.orphans.size
            return missing?"含 "+missing+" 个残留路由":devices.length?onlineCount+" / "+devices.length+" 台在线":"尚无设备"
        }
        if(index===-2)return "设备已删除"
        var d=devices[index];return d?(d.protocol||"")+" · "+(d.endpoint||""):""
    }
    function isOnline(index){return index>=0&&!!devices[index]&&devices[index].online}
    function routeColor(index){
        if(index===-2 || (index===-1 && store.layout.orphans.size))return theme.amber
        if(index===-1 && onlineCount>0 && onlineCount<devices.length)return theme.amber
        return (index===-1?onlineCount>0:isOnline(index))?theme.green:theme.muted
    }
    function addVariable(){
        if(!canConfigure)return
        if(!devices.length){notify("请先在设备管理中添加设备");return}
        var idx=deviceIndex>=0?deviceIndex:current&&current.device>=0?current.device:0
        editor.showFor(null,!store.hasRaw(idx),idx)
    }
    function batchRead(){
        if(!canOperate)return
        var list=visibleRows.filter(r=>r.kind!=="自由协议"&&r.access!=="WO")
        var accepted=0
        for(const row of list)if(live.request(row,"read","",true))accepted++
        notify("批量读取已受理 "+accepted+"/"+list.length+" 条")
    }
    function selectRow(key){selectedKey=key;if(floating)revealDetails=true}
    function togglePolling(key){
        const row=store.lookup(key)
        if(!canConfigure || !row)return
        // In the polling filter, the selected row disappears. Keep its neighbour selected.
        const index=filterMode==="polling" && currentKey===key ? visibleRows.indexOf(row) : -1
        if(!store.updateConfig(key,{poll:!row.poll}))return
        if(index>=0)selectedKey=visibleRows[Math.min(index,visibleRows.length-1)]?.key || ""
    }
    function readSelected(){
        if(!canOperate)return
        if(!current||!isOnline(current.device)||current.access==="WO")return
        live.request(current,"read","",false)
    }
    function writeSelected(input){
        if(!current)return false
        return requestWrite(current.key,input)
    }
    property int loginEpoch:0
    onActorChanged:++loginEpoch
    onCanOperateChanged:if(!canOperate)++loginEpoch
    function requestWrite(key,input){
        const epoch=loginEpoch
        return canOperate && workspace.requestCommand(key,input,0,null,
            {name:actor?"本机 · "+actor:"本机手动",actor,desktop:true,valid:()=>view.canOperate && epoch===view.loginEpoch})
    }
    function openRaw(key){
        if(!canConfigure)return
        var row=store.lookup(key || (current?current.key:""))
        if(!row||row.kind!=="自由协议")return
        selectedKey=row.key;rawKey=row.key;rawPopup.route=row.deviceId
        rawPopup.showFor(nameOf(row.device),row.name,row.rxStart,row.rxEnd,row.txStart,row.txEnd,row.value,row)
    }
    function askRemove(){
        if(!canConfigure)return
        if(!current||current.templateName||current.templateId)return
        deleteSnapshot=rowConfig(current)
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
            id:toolbar
            readonly property bool stacked:view.narrowRoutes && view.height>=360
            Layout.fillWidth:true;Layout.preferredHeight:stacked?86:50;color:view.theme.surface
            Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:view.theme.line}
            GridLayout {
                anchors.fill:parent;anchors.leftMargin:15;anchors.rightMargin:15
                anchors.topMargin:toolbar.stacked?7:0
                columns:toolbar.stacked?1:2;columnSpacing:14;rowSpacing:0
                RowLayout {
                    spacing:9;Layout.fillWidth:toolbar.stacked
                    Label{text:"变量配置";font.pixelSize:15;font.weight:Font.Bold;color:view.theme.ink}
                    Label{objectName:"variableCount";text:table.visibleCount+" 个变量"}
                    Item{visible:toolbar.stacked;Layout.fillWidth:true}
                    WorkbenchComboBox {
                        objectName:"compactRoutePicker";theme:view.theme;visible:view.narrowRoutes
                        Accessible.name:"选择设备";Layout.preferredWidth:130
                        model:view.rails.map(r=>view.nameOf(r.index,r.route))
                        currentIndex:view.rails.findIndex(r=>r.index===view.deviceIndex && (r.index!==-2 || r.route===view.orphanRoute))
                        onActivated:index=>view.chooseRoute(view.rails[index])
                    }
                    VarAction {theme:view.theme;visible:view.narrowRoutes;text:"管理设备";onClicked:view.manageDevices()}
                }
                ActionStrip {
                    objectName:"variableToolbar"
                    Layout.fillWidth:true;Layout.minimumWidth:0;Layout.fillHeight:true;spacing:7
                    Item{Layout.fillWidth:true}
                    VarAction{objectName:"variableBatchRead";theme:view.theme;enabled:view.canOperate;text:"批量读取";onClicked:view.batchRead()}
                    VarAction{theme:view.theme;visible:view.canConfigure;text:"批量改地址";onClicked:tools.openMode("rewrite")}
                    VarAction{theme:view.theme;visible:view.canConfigure;text:"导出 JSON";onClicked:tools.openMode("export")}
                    VarAction{theme:view.theme;visible:view.canConfigure;text:"导入 JSON";onClicked:tools.openMode("import")}
                    LineChoice{
                        id:templatePicker;visible:view.canConfigure && view.width>985;theme:view.theme
                        Layout.preferredWidth:view.width>1100?164:140;Layout.preferredHeight:32
                        placeholder:"选择寄存器模板";options:view.templateList.map(t=>({key:t.id,label:t.name}))
                        chosen:view.templateList.some(t=>t.id===view.chosenTemplateId)?view.chosenTemplateId:""
                        onPicked:key=>view.chosenTemplateId=key
                    }
                    VarAction{objectName:"variableTemplateApply";visible:view.canConfigure;theme:view.theme;text:view.chosenTemplateId?"重新同步模板":"应用模板";onClicked:view.openTemplate("")}
                    VarAction{theme:view.theme;text:"清理残留路由";visible:view.canConfigure && view.deviceIndex===-2&&!!view.orphanRoute;onClicked:{
                        view.clearOrphanId=view.orphanRoute
                        view.deleteLabel=view.clearOrphanId+" · 将删除 "+store.rows.filter(r=>r.device===-2&&r.deviceId===view.clearOrphanId).length+" 条无所属设备的变量"
                        confirmDelete.open()
                    }}
                    VarAction{theme:view.theme;text:"解除模板";visible:view.canConfigure && view.deviceIndex>=0 && view.currentRows.some(r=>r.templateId||r.templateName);onClicked:{
                        view.detachDeviceId=view.devices[view.deviceIndex].id
                        view.deleteLabel=view.nameOf(view.deviceIndex)+" · 将删除 "+view.currentRows.filter(r=>r.templateId||r.templateName).length+" 条模板变量"
                        confirmDelete.open()
                    }}
                }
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
                            Accessible.description:routeIndex<0?view.detailOf(routeIndex):(view.isOnline(routeIndex)?"在线":"离线")
                            background:Rectangle {
                                color:deviceButton.chosen?view.theme.accentSoft:deviceButton.hovered?view.theme.elevated:view.theme.surface
                                Rectangle{visible:deviceButton.chosen;width:3;height:parent.height;color:view.theme.accent}
                                Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:view.theme.line;opacity:.74}
                            }
                            contentItem:RowLayout {
                                spacing:8
                                Rectangle{Layout.preferredWidth:8;Layout.preferredHeight:8;Layout.alignment:Qt.AlignTop;Layout.topMargin:8;radius:4;color:view.routeColor(deviceButton.routeIndex)}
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
                id:table;canConfigure:view.canConfigure;Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumWidth:200
                theme:view.theme;rows:view.visibleRows;pointStore:store;deviceFilter:view.deviceIndex;orphanDeviceId:view.orphanRoute;selectedKey:view.currentKey;allDevices:view.deviceIndex===-1
                scopeName:view.nameOf(view.deviceIndex);scopeHint:view.routeSummary(view.devices[view.deviceIndex])+view.currentRows.length+" 变量 · "+view.currentRows.filter(r=>r.poll).length+" 轮询";filter:view.filterMode;routeLabel:view.nameOf
                onSelectRow:key=>view.selectRow(key)
                onTogglePoll:key=>view.togglePolling(key)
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
    TrendDialog {id:trend;theme:view.theme;workspace:view.workspace}
    VarInspector {
        cadence:{
            const runtime=view.workspace.runtime
            void runtime?.diagnosticsRevision
            return entry && online && runtime?.pollStats ? runtime.pollStats(entry.key) : null
        }
        lastWrite:entry && view.workspace.journal ? view.workspace.journal.lastWrite(view.workspace.live.wireSignature(entry)) : null
        id:inspector;canOperate:view.canOperate;canConfigure:view.canConfigure;objectName:"variableInspector";theme:view.theme;anchors.right:parent.right;anchors.rightMargin:14;y:panes.y;height:panes.height
        width:view.floating?Math.min(304,view.width*.72):view.compact?239:Math.min(304,Math.max(281,view.width*.249))
        visible:!view.floating||view.revealDetails;canDismiss:view.floating;entry:view.current;online:view.current?view.isOnline(view.current.device):false;deviceName:view.current?view.nameOf(view.current.device):"";byteLength:view.current?(store.byteCount(view.current.kind)||(['String','Hex'].includes(view.current.kind)?view.current.byteLength||2:0)):0
        onDismiss:view.revealDetails=false
        onTrendRequested:if(entry)trend.showPoint(entry.key)
        onReadRequested:view.readSelected()
        onWriteRequested:value=>view.writeSelected(value)
        onRawRequested:view.openRaw()
        onRemoveRequested:view.askRemove()
        onEditRequested:if(view.canConfigure && view.current)editor.showFor(view.current,!store.hasRaw(view.current.device,view.current.key),view.current.device)
    }
    VarEditor {
        id:editor;objectName:"variableEditor";theme:view.theme;deviceChoices:view.deviceChoices;runtime:view.runtime
        availability:function(index,key){return !store.hasRaw(index,key)}
        onSubmitted:function(fields){
            if(!view.canConfigure)return
            if(!editor.routeUnchanged() || (fields.key && view.rowConfig(store.lookup(fields.key))!==view.rowConfig(editor.original))){
                editor.errorText="设备或变量已变更，请重新打开编辑窗口"
                return
            }
            var target=fields.device
            if(fields.kind==="自由协议"&&store.hasRaw(target,fields.key)){view.notify("该设备已存在自由协议变量");return}
            const key=store.save(target,fields)
            if(!key){editor.errorText=store.saveError;return}
            editor.close()
            if(view.deviceIndex!==-1&&view.deviceIndex!==target)view.deviceChosen(target)
            if(view.filterMode!=="all")view.filterMode="all"
            table.query="";view.selectedKey=key
            view.notify(fields.key?"已更新变量":"已添加变量")
        }
    }
    RawPreview {
        id:rawPopup;objectName:"rawTerminal";theme:view.theme
        scopeDescription:{const row=store.lookup(view.rawKey),d=row?view.devices[row.device]:null
            return d && (d.transport==="serial" || (!d.transport && /^(COM\d+\b|\/dev\/)/i.test(d.endpoint)))?"收发期间，同一串口上所有设备的常规读写暂停。":"收发期间，该设备的常规读写暂停。"}
        onClearRequested:if(live.terminal && typeof view.runtime?.clearRawDisplay==="function")view.runtime.clearRawDisplay(live.terminal.id,live.terminal.token)
        linkOnline:{const r=store.lookup(view.rawKey);return !!r && view.isOnline(r.device)}
        onStartRequested:{if(!view.canConfigure || !live.beginRaw(store.lookup(view.rawKey))){rawPopup.feedback="通道未就绪";rawPopup.invalid=true}}
        onStopRequested:live.endRaw()
        onSendRequested:(payload,hex)=>{if(view.canConfigure)live.sendRaw(payload,hex)}
        onOptionsEdited:function(changes){if(!view.canConfigure)return;const row=store.lookup(view.rawKey);if(row?.kind==="自由协议"&&row.deviceId===route)store.updateConfig(row.key,changes)}
    }
    ApplyTemplate {
        id:templateApply;objectName:"applyTemplateDialog";theme:view.theme;store:view.store;devices:view.devices;records:view.templateRecords
        onApplied:(index,message)=>{view.chosenTemplateId=templateId;view.deviceChosen(index);view.notify(message)}
    }
    VarBulkPanel {id:tools;objectName:"variableBulkTools";theme:view.theme;fileStore:view.fileStore;store:view.store;devices:view.deviceChoices;selectedRoute:view.devices[view.deviceIndex]?.id||(view.deviceIndex===-2?view.orphanRoute:"");onNotify:message=>view.notify(message)}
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
                    if(!view.canConfigure)return
                    if(view.clearOrphanId){if(!store.commitRows(store.rows.filter(r=>r.device!==-2||r.deviceId!==view.clearOrphanId)))return;view.deviceChosen(-1);view.notify("已清理残留路由")}
                    else if(view.detachDeviceId){const count=store.detachTemplate(view.detachDeviceId);if(count<0)return;view.chosenTemplateId="";view.notify("已解除模板 · 删除 "+count+" 条模板变量")}
                    else {
                        if(view.deleteSnapshot!==view.rowConfig(store.lookup(view.deleteKey))){
                            view.notify("变量已变更，请重新核对后删除");confirmDelete.close();return
                        }
                        if(!store.remove(view.deleteKey))return
                        view.notify("已删除变量")
                    }
                    confirmDelete.close()
                }}
            }
        }
    }
}
