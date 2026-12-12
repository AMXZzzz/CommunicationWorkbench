pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as FileDialogs
import "../Domain/DeviceStatus.js" as Status
import "../Domain/WebExchange.js" as Exchange
import "../../../remote/endpoints.js" as Endpoints

Item {
    id: page
    required property var theme
    property var devices: []
    property var protocols: ["modbus-tcp","modbus-rtu","modbus-ascii","panasonic-mewtocol","siemens-s7-1200","siemens-s7-200smart","raw-tcp","raw-serial"]
    property var runtime: null
    property var fileStore:null
    FileDialogs.FileDialog {
        id:loadDevices;title:"导入设备";nameFilters:["设备 JSON (*.json)"]
        onAccepted:{const r=page.fileStore.readText(selectedFile);if(r.error)page.problem=r.error;else jsonField.text=r.text}
    }
    FileDialogs.FileDialog {
        id:saveDevices;title:"导出设备";nameFilters:["设备 JSON (*.json)"];defaultSuffix:"json";fileMode:FileDialogs.FileDialog.SaveFile
        onAccepted:{const e=page.fileStore.writeText(selectedFile,jsonField.text);if(e)page.problem=e;else page.notify("设备配置已导出")}
    }
    property var serialPorts: []
    readonly property string editingProtocol: protocolPicker.currentText
    readonly property var editingMedia:runtime && typeof runtime.protocolTransports==="function" ? runtime.protocolTransports(editingProtocol) :
        ["modbus-rtu","modbus-ascii","panasonic-mewtocol"].includes(editingProtocol)?["tcp","serial"]:editingProtocol==="raw-serial"?["serial"]:["tcp"]
    property string originalEndpoint: ""
    readonly property bool serialEditor: editingMedia.length === 1 ? editingMedia[0] === "serial"
        : transportPicker.currentIndex === 1 || transportPicker.currentIndex === 0 && Endpoints.prefersSerial(editingProtocol, originalEndpoint)
    readonly property bool rawEditor: Endpoints.isRawProtocol(editingProtocol)
    readonly property string portDefault: Endpoints.defaultTcpPort(editingProtocol)
    readonly property var tcpAddress: Endpoints.tcpFields(editingProtocol, hostField.text, tcpPortField.text)
    readonly property bool endpointReady: editorMode !== "edit" || serialEditor || !tcpAddress.error
    signal selectDevice(int index)
    signal connectionRequested(int index, bool online)
    signal removeRequested(int index)
    signal updateDevices(var records)
    signal notify(string message)
    function focusSearch() { query.forceActiveFocus(); query.selectAll() }
    property string statusFilter: "all"
    property string editorMode: ""
    property int editIndex: -1
    property string draftRouteId: ""
    property string problem: ""
    readonly property int onlineCount: devices.filter(d => d.online).length
    readonly property bool filtered: statusFilter!=="all" || !!query.text.trim()
    readonly property var toConnect: matching.filter(i=>Status.canConnect(devices[i]))
    readonly property var toDisconnect: matching.filter(i=>!Status.canConnect(devices[i]))
    readonly property int deviceCount: devices.length
    readonly property var allIndices: Array.from({length:deviceCount},(_,i)=>i)
    readonly property var lastMatch: ({indices:[]})
    readonly property var matching: {
        const term = query.text.trim().toLowerCase()
        if(!term && statusFilter==="all")return allIndices
        const indices=allIndices.filter(i => {
            const d = devices[i]
            if(!d)return false
            const status = statusFilter === "all" || Status.code(d)===statusFilter
            return status && (!term || [d.name,d.protocol,d.endpoint,d.id].join(" ").toLowerCase().includes(term))
        })
        const previous=lastMatch.indices
        if(indices.length===previous.length && indices.every((index,i)=>index===previous[i]))return previous
        lastMatch.indices=indices
        return indices
    }
    function changeConnection(indices,online) {
        for (const index of indices) connectionRequested(index,online)
    }
    function edit(index) {
        editIndex=index; editorMode="edit"; problem=""
        const d=index>=0 ? devices[index] : {name:"",protocol:"modbus-tcp",endpoint:"",station:"1",order:"ABCD"}
        if(d.id)draftRouteId=d.id
        else do {draftRouteId=Math.floor(Math.random()*0x100000000).toString(16).padStart(8,"0")} while(devices.some(existing=>existing.id.toLowerCase()===draftRouteId))
        nameField.text=d.name
        originalEndpoint=String(d.endpoint || "")
        protocolPicker.currentIndex = protocols.indexOf(d.protocol)
        const transport=String(d.transport || "").toLowerCase()
        transportPicker.currentIndex=transport==="serial"?1:transport==="tcp"?2:0
        const tcp=Endpoints.splitTcpEndpoint(serialEditor ? "" : originalEndpoint)
        hostField.text=tcp.host;tcpPortField.text=tcp.port
        const serial=serialEditor ? /^([^\s·,]+)(?:\s*[·, ]\s*(\d+)\s+([5-8])([NEOMS])(1\.5|1|2))?$/i.exec(originalEndpoint) : null
        refreshPorts(serial && !serial[1].includes(":") ? serial[1] : "")
        baudPicker.editText=serial?.[2] || "9600"
        dataPicker.currentIndex=dataPicker.model.indexOf(serial?.[3] || (d.protocol==="modbus-ascii"?"7":"8"))
        parityPicker.currentIndex=parityPicker.model.indexOf((serial?.[4] || "N").toUpperCase())
        stopPicker.currentIndex=stopPicker.model.indexOf(serial?.[5] || "1")
        rackField.text=String(d.rack ?? 0); slotField.text=String(d.slot ?? (d.protocol==="siemens-s7-200smart"?0:1))
        stationField.text=String(d.station ?? "1")
        orderField.currentIndex=orderField.model.indexOf(String(d.order || defaultByteOrder(d.protocol)).toUpperCase())
        timeoutField.text=String(d.timeoutMs ?? 2000)
        autoLink.checked=d.autoConnect!==false
        intervalField.text=d.minIoIntervalMs===undefined?"":String(d.minIoIntervalMs)
        editor.open()
    }
    function refreshPorts(current) {
        serialPorts=runtime && typeof runtime.availableSerialPorts==="function" ? runtime.availableSerialPorts() : []
        portPicker.editText=current
    }
    function defaultByteOrder(protocol) {
        return runtime && typeof runtime.defaultByteOrder==="function" ? runtime.defaultByteOrder(protocol)
            : protocol==="panasonic-mewtocol" ? "CDAB" : "ABCD"
    }
    function transfer(mode) {
        editorMode=mode; problem=""
        jsonField.text=mode==="export" ? JSON.stringify(devices.map(d=>{
            const copy=Object.assign({},d); delete copy.online; delete copy.state; delete copy.lastError; return copy
        }),null,2) : ""
        editor.open()
    }
    function exportWeb(){
        try{jsonField.text=JSON.stringify(devices.map(Exchange.exportDevice),null,2);problem=""}
        catch(e){problem=e.message}
    }
    function save(connectNow=false) {
        let records=devices.slice()
        if (editorMode==="import") {
            try {
                const incoming=JSON.parse(jsonField.text)
                if (!Array.isArray(incoming) || !incoming.length) throw Error("请提供包含设备的 JSON 数组")
                for (const row of incoming) {
                    const d=row && (row.RouteId || row.routeId)?Exchange.device(Exchange.fields(row)):row
                    if (!d || typeof d.id!=="string" || !d.id.trim() || typeof d.name!=="string" || !d.name.trim() || typeof d.endpoint!=="string" || typeof d.protocol!=="string" || !d.protocol.trim()) throw Error("每条设备需有 ID、名称、协议和端点")
                    const idx=records.findIndex(row=>row.id===d.id)
                    const record={id:d.id,name:d.name,endpoint:d.endpoint,protocol:d.protocol,station:String(d.station ?? "—"),order:String(d.order ?? defaultByteOrder(d.protocol)).toUpperCase(),online:false,state:"未连接"}
                    if(!orderField.model.includes(record.order)) throw Error("字节序应为 ABCD、BADC、CDAB 或 DCBA")
                    if(!protocols.includes(record.protocol)) throw Error("不支持的协议：" + record.protocol)
                    if(d.autoConnect!==undefined)record.autoConnect=d.autoConnect!==false
                    if(d.minIoIntervalMs!==undefined) {
                        const interval=Number(d.minIoIntervalMs)
                        if(!Number.isInteger(interval) || interval<0 || interval>2147483647)throw Error("最小 I/O 间隔需为非负整数")
                        record.minIoIntervalMs=interval
                    }
                    if (d.transport) {
                        record.transport=String(d.transport).toLowerCase()
                        if (!["serial","tcp"].includes(record.transport)) throw Error("传输方式应为 TCP 或串口")
                    }
                    if(record.protocol.startsWith("siemens")) {record.rack=Number(d.rack ?? 0);record.slot=Number(d.slot ?? (record.protocol==="siemens-s7-200smart"?0:1))}
                    if(d.timeoutMs!==undefined){
                        const ms=Number(d.timeoutMs)
                        if(!Number.isInteger(ms) || ms<100 || ms>60000) throw Error("超时应为 100–60000 毫秒：" + d.name)
                        record.timeoutMs=ms
                    }
                    if(idx<0) records.push(record); else records[idx]=record
                }
            } catch(e) { problem=String(e.message || e); return }
        } else {
            const protocol=protocolPicker.currentText
            let endpoint=tcpAddress.endpoint
            if(serialEditor) {
                const port=portPicker.editText.trim(), baud=baudPicker.editText.trim()
                if(!port || !/^\d+$/.test(baud) || Number(baud)<1 || Number(baud)>2147483647){problem="请填写串口名称和有效波特率";return}
                if(protocol==="modbus-rtu" && dataPicker.currentText!=="8"){problem="Modbus RTU 需要 8 个数据位";return}
                endpoint=port+" · "+baud+" "+dataPicker.currentText+parityPicker.currentText+stopPicker.currentText
            } else if(tcpAddress.error) {problem=tcpAddress.error;return}
            if(!nameField.text.trim() || !endpoint || !protocol) { problem="请填写设备名称、协议和连接端点";return }
            let item = editIndex<0 ? {id:draftRouteId,online:false,state:"已暂停"} : Object.assign({},devices[editIndex])
            item.name=nameField.text.trim();item.protocol=protocol;item.endpoint=endpoint
            item.autoConnect=connectNow||autoLink.checked
            if(transportPicker.visible && transportPicker.currentIndex>0) item.transport=transportPicker.currentIndex===1?"serial":"tcp"
            else delete item.transport
            if(protocol.startsWith("siemens")){
                if(!rackField.acceptableInput || !slotField.acceptableInput){problem="请填写有效的机架和槽位";return}
                item.rack=Number(rackField.text);item.slot=Number(slotField.text)
            }
            if(!rawEditor && orderField.currentIndex<0){problem="请选择设备字节序";return}
            item.station=rawEditor ? item.station ?? "—" : stationField.text.trim() || "—"
            item.order=rawEditor ? item.order || "ABCD" : orderField.currentText
            if(timeoutField.text.trim() && !timeoutField.acceptableInput){problem="超时应为 100–60000 毫秒";return}
            const ms=Number(timeoutField.text.trim() || 2000)
            if(ms===2000) delete item.timeoutMs; else item.timeoutMs=ms
            if(intervalField.text.trim()){
                if(!intervalField.acceptableInput){problem="最小 I/O 间隔需为非负整数";return}
                item.minIoIntervalMs=Number(intervalField.text)
            }else delete item.minIoIntervalMs
            if(editIndex<0) records.push(item); else records[editIndex]=item
        }
        updateDevices(records)
        editor.close();notify("设备配置已更新")
    }
    function slotColor(protocol) {
        return protocol.includes("siemens") ? "#4388EB" : protocol.includes("panasonic") ? "#A467EE" : protocol.includes("raw") || protocol.includes("ascii") ? "#15B695" : "#ECAA23"
    }
    component Label: Text { color:page.theme.ink;font.family:page.theme.font;font.pixelSize:13;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight }
    component Small: Label {font.pixelSize:12;color:page.theme.muted}
    component Action: VarAction {theme:page.theme}
    component Field: VarInput {theme:page.theme}
    TextMetrics {
        id: widestStatus
        font.family: page.theme.font
        font.pixelSize: 12
        text: "● " + Status.labels.error
    }
    ColumnLayout {
        anchors.fill: parent; spacing: 0
        Rectangle {
            Layout.fillWidth: true;implicitHeight:50;color:page.theme.surface
            Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:page.theme.line}
            RowLayout {
                anchors.fill:parent; anchors.leftMargin:16;anchors.rightMargin:16;spacing:8
                ActionStrip {
                    objectName:"deviceActions";Layout.fillWidth:true;Layout.minimumWidth:0;Layout.fillHeight:true
                    Label {text:"设备管理";font.family:page.theme.headingFont;font.pixelSize:15;font.weight:Font.DemiBold}
                    Small {text:"设备 "+page.devices.length}
                    Small {text:"在线 "+page.onlineCount;color:page.theme.okInk}
                    Item {Layout.fillWidth:true}
                    Action {text:"导出 JSON";onClicked:page.transfer("export")}
                    Action {text:"导入 JSON";onClicked:page.transfer("import")}
                    Action {text:"变量配置";onClicked:page.selectDevice(-1)}
                    Action {objectName:"devConnectMatching";text:(page.filtered?"连接筛选设备":"连接设备")+"（"+page.toConnect.length+"）";enabled:page.toConnect.length>0;onClicked:page.changeConnection(page.toConnect.slice(),true)}
                    Action {objectName:"devDisconnectMatching";text:(page.filtered?"断开筛选设备":"断开设备")+"（"+page.toDisconnect.length+"）";enabled:page.toDisconnect.length>0;onClicked:page.changeConnection(page.toDisconnect.slice(),false)}
                }
                Action {objectName:"devAdd";text:"＋ 添加设备";primary:true;onClicked:page.edit(-1)}
            }
        }
        Flickable {
            id: body;Layout.fillWidth:true;Layout.fillHeight:true;contentWidth:width;contentHeight:content.implicitHeight+32
            clip:true;boundsBehavior:Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar {}
            Column {
                id:content;x:16;y:16;width:body.width-32;spacing:14
                GridLayout {
                    width:content.width;columns:width < 570 ? 1 : 4;columnSpacing:10;rowSpacing:6
                    Field {id:query;objectName:"devSearch";Layout.preferredWidth:Math.min(240,page.width*.25);placeholderText:"搜索设备名称 / IP / 串口 / 协议…";Accessible.name:"搜索设备"}
                    Row {
                        id:segments;spacing:4
                        Repeater {
                            model:Status.filters
                            delegate:AbstractButton {
                                id:f;required property string modelData
                                readonly property bool chosen: page.statusFilter === modelData
                                readonly property bool isAll: modelData === "all"
                                readonly property int count: isAll ? page.devices.length : page.devices.filter(d => Status.code(d) === modelData).length
                                readonly property color tone: isAll ? (chosen ? page.theme.accentInk : page.theme.ink)
                                                            : modelData === "online" ? page.theme.okInk
                                                            : modelData === "connecting" ? page.theme.accentInk
                                                            : modelData === "reconnecting" ? page.theme.amber
                                                            : modelData === "error" ? page.theme.red
                                                            : page.theme.muted
                                implicitWidth:segRow.implicitWidth+16;implicitHeight:28;padding:0;hoverEnabled:true
                                objectName:"devFilter_"+modelData;Accessible.name:Status.labels[modelData]+" "+count
                                onClicked:page.statusFilter=modelData
                                background:Rectangle {
                                    radius:page.theme.buttonRadius;border.width:page.theme.frameWidth
                                    color:f.isAll
                                        ? (f.chosen ? page.theme.accentSoft : page.theme.recessed)
                                        : Qt.tint(page.theme.recessed, Qt.alpha(f.tone, f.chosen ? 0.22 : f.count > 0 && f.modelData !== "offline" ? 0.11 : 0.045))
                                    border.color:f.visualFocus ? page.theme.ink
                                        : f.isAll
                                            ? (f.chosen ? Qt.alpha(page.theme.accentInk, 0.72) : page.theme.line)
                                            : Qt.alpha(f.tone, f.chosen ? 0.85 : f.hovered ? 0.62 : f.count > 0 && f.modelData !== "offline" ? 0.50 : 0.30)
                                    Behavior on color { enabled:page.theme.motionEnabled; ColorAnimation { duration:page.theme.feedbackDuration } }
                                    Behavior on border.color { enabled:page.theme.motionEnabled; ColorAnimation { duration:page.theme.feedbackDuration } }
                                    InteractionTint { theme:page.theme; hovered:f.hovered; pressed:f.down }
                                }
                                contentItem:Item {
                                    Row {
                                        id:segRow;anchors.centerIn:parent;spacing:5
                                        Rectangle { visible:!f.isAll; anchors.verticalCenter:parent.verticalCenter; width:6; height:6; radius:3; color:f.tone }
                                        Small { anchors.verticalCenter:parent.verticalCenter; text:Status.labels[f.modelData]; font.weight:f.chosen?Font.Bold:Font.DemiBold; color:f.isAll && !f.chosen ? page.theme.muted : f.tone }
                                        Small { anchors.verticalCenter:parent.verticalCenter; font.family:page.theme.mono; font.pixelSize:11; font.bold:f.chosen || (f.count>0 && f.modelData!=="offline"); text:String(f.count); color:f.chosen || (f.count>0 && f.modelData!=="offline") ? f.tone : page.theme.muted }
                                    }
                                }
                            }
                        }
                    }
                    Item {visible:content.width>=570;Layout.fillWidth:true}
                    Small {visible:page.width>950;text:"连接状态来自通讯内核"}
                }
                Grid {
                    id:grid;width:content.width;columnSpacing:10;rowSpacing:10
                    columns:Math.max(1,Math.floor((width+columnSpacing)/(260+columnSpacing)))
                    readonly property real cardWidth:Math.min(308,Math.floor((width-(columns-1)*columnSpacing)/columns))
                    readonly property int cardHeight: 160
                    Repeater {
                        model:page.matching
                        delegate:Rectangle {
                            id:card;required property int modelData
                            objectName:"devCard"+modelData
                            readonly property var record:page.devices[modelData]
                            readonly property string statusCode:Status.code(record)
                            readonly property color statusInk:record.online?page.theme.okInk:statusCode==="error"?page.theme.red:statusCode==="offline"?page.theme.muted:page.theme.amber
                            width:grid.cardWidth;height:grid.cardHeight;radius:page.theme.panelRadius;color:page.theme.surface;clip:true
                            border.color:cardHover.hovered ? page.theme.accentInk : page.theme.line
                            border.width:page.theme.frameWidth
                            HoverHandler { id:cardHover; blocking:false }
                            Behavior on border.color {enabled:page.theme.motionEnabled;ColorAnimation {duration:page.theme.feedbackDuration}}
                            Column {
                                x:card.border.width;y:card.border.width;width:card.width-2*card.border.width
                                Rectangle {
                                    width:parent.width;height:40;color:page.theme.elevated
                                    RowLayout {
                                        anchors.fill:parent;anchors.leftMargin:10;anchors.rightMargin:10;anchors.topMargin:3;anchors.bottomMargin:3;spacing:8
                                        Rectangle {implicitWidth:4;Layout.fillHeight:true;radius:2;color:page.slotColor(card.record.protocol)}
                                        Column {
                                            Layout.fillWidth:true
                                            Label {width:parent.width;text:card.record.name;font.weight:Font.DemiBold
                                                ToolTip.visible:truncated && nameHover.hovered;ToolTip.text:text;HoverHandler{id:nameHover}}
                                            Small {width:parent.width;text:card.record.protocol;font.family:page.theme.mono}
                                        }
                                        Rectangle {
                                            objectName:"devStatus"+card.modelData
                                            implicitWidth:Math.ceil(widestStatus.advanceWidth)+12;implicitHeight:23;radius:4;color:Qt.alpha(card.statusInk,.11);border.color:Qt.alpha(card.statusInk,.48)
                                            Small {anchors.centerIn:parent;text:"● "+Status.labels[card.statusCode];color:card.statusInk}
                                        }
                                    }
                                }
                                Column {
                                    width:parent.width-20;x:10;topPadding:2
                                    Repeater {
                                        model:[["路由 ID",card.record.id],["连接端点",card.record.endpoint]]
                                        delegate:Item {
                                            id:field;required property var modelData;required property int index
                                            width:card.width-22;height:18
                                            Small {anchors.left:parent.left;anchors.verticalCenter:parent.verticalCenter;text:field.modelData[0]}
                                            Small {anchors.right:parent.right;anchors.verticalCenter:parent.verticalCenter;width:parent.width-58;horizontalAlignment:Text.AlignRight;text:field.modelData[1];color:field.index===1?page.theme.accentInk:page.theme.ink;font.weight:Font.DemiBold;font.family:page.theme.mono
                                                ToolTip.visible:truncated && valueHover.hovered;ToolTip.text:text;HoverHandler{id:valueHover}}
                                            Rectangle {anchors.bottom:parent.bottom;width:parent.width;height:1;color:page.theme.line;opacity:.55}
                                        }
                                    }
                                    RowLayout {
                                        width:parent.width;height:19;spacing:6
                                        readonly property bool raw:Endpoints.isRawProtocol(card.record.protocol)
                                        Small {text:parent.raw?"传输方式":"站号"}
                                        Small {Layout.fillWidth:true;text:parent.raw?(card.record.protocol==="raw-tcp"?"TCP 客户端":"串口"):card.record.station ?? "—";color:page.theme.ink;font.family:page.theme.mono}
                                        Small {visible:!parent.raw;text:"字节序"}
                                        Small {visible:!parent.raw;text:card.record.order ?? "—";color:page.theme.ink;font.family:page.theme.mono}
                                    }
                                    Small {width:parent.width;height:18;maximumLineCount:1;textFormat:Text.PlainText
                                        text:card.record.online ? "" : card.record.lastError || "";color:card.statusInk
                                        ToolTip.visible:truncated && errorHover.hovered;ToolTip.text:text;HoverHandler{id:errorHover}}
                                }
                            }
                            RowLayout {
                                x:10;y:card.height-40;width:card.width-20;height:32;spacing:6
                                Action {objectName:"devConnection"+card.modelData;Layout.fillWidth:true;Layout.preferredWidth:1;text:card.statusCode==="connecting"?"取消":card.statusCode==="reconnecting"?"停止重连":card.record.online?"断开":"连接";primary:Status.canConnect(card.record);onClicked:page.changeConnection([card.modelData],Status.canConnect(card.record))}
                                Action {objectName:"devEdit"+card.modelData;Layout.fillWidth:true;Layout.preferredWidth:1;text:"编辑";onClicked:page.edit(card.modelData)}
                                Action {objectName:"devVars"+card.modelData;text:"变量";onClicked:page.selectDevice(card.modelData)}
                            }
                        }
                    }
                    Action {
                        objectName:"devAddTile";visible:!page.filtered;width:grid.cardWidth;height:grid.cardHeight
                        text:"＋  添加设备路由";Accessible.name:"添加设备路由";onClicked:page.edit(-1)
                    }
                }
                Small {visible:page.filtered && page.matching.length===0;text:"当前筛选下没有设备"}
            }
        }
    }
    WorkbenchPopup {
        theme: page.theme
        id:editor;objectName:"devDialog";parent:Overlay.overlay;anchors.centerIn:parent;width:Math.min(520,parent?parent.width-32:520)
        height:Math.min(form.implicitHeight+32,parent?parent.height-16:600);modal:true;focus:true;padding:16;closePolicy:Popup.CloseOnEscape
        background:Rectangle {radius:8;color:page.theme.surface;border.color:page.theme.borderStrong}
        scrimColor: "#7506090B"
        onAboutToShow:{if(page.editorMode==="edit")nameField.forceActiveFocus();else jsonField.forceActiveFocus()}
        contentItem:ColumnLayout {
            id:form;spacing:10
            Label {text:page.editorMode==="edit"?(page.editIndex<0?"添加设备":"编辑设备"):page.editorMode==="export"?"导出设备 JSON":"导入设备 JSON";font.pixelSize:17;font.weight:Font.DemiBold}
            FormViewport {
                objectName:"deviceFormScroll";Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0;spacing:form.spacing
                GridLayout {
                    visible:page.editorMode==="edit";columns:2;rowSpacing:8;columnSpacing:12;Layout.fillWidth:true
                    Small {text:"设备名称"} Field {id:nameField;objectName:"devName";Layout.fillWidth:true;selectByMouse:true;Accessible.name:"设备名称"}
                    Small {text:"路由 ID"} Small {text:page.draftRouteId;font.family:page.theme.mono;Layout.fillWidth:true;elide:Text.ElideMiddle}
                    Small {text:"通讯协议"}
                    WorkbenchComboBox { theme:page.theme;id:protocolPicker;objectName:"devProtocol";Layout.fillWidth:true;model:page.protocols;Accessible.name:"通讯协议"
                        onActivated:{
                            transportPicker.currentIndex=0
                            orderField.currentIndex=orderField.model.indexOf(page.defaultByteOrder(currentText))
                            if(currentText.startsWith("siemens-")){rackField.text="0";slotField.text=currentText==="siemens-s7-1200"?"1":"0"}
                            if(currentText==="modbus-rtu" || currentText==="modbus-ascii")
                                dataPicker.currentIndex=dataPicker.model.indexOf(currentText==="modbus-rtu"?"8":"7")
                        }}
                    Small {visible:transportPicker.visible;text:"传输方式"}
                    WorkbenchComboBox { theme:page.theme;id:transportPicker;objectName:"devTransport";Layout.fillWidth:true
                        visible:page.editingMedia.length>1
                        model:["按端点自动识别","串口","TCP"];Accessible.name:"传输方式"}
                    Small {visible:!page.serialEditor;text:"设备 IP / 主机名"}
                    Field {
                        id:hostField;objectName:"devHost";visible:!page.serialEditor;Layout.fillWidth:true
                        Accessible.name:"设备 IP 或主机名";placeholderText:"例如 192.168.1.50 或 scanner.local"
                        onEditingFinished:{
                            const pasted=Endpoints.splitTcpEndpoint(text)
                            if(pasted.port && !page.tcpAddress.error){tcpPortField.text=pasted.port;text=pasted.host}
                        }
                    }
                    Small {visible:!page.serialEditor;text:"TCP 端口"}
                    Field {
                        id:tcpPortField;objectName:"devTcpPort";visible:!page.serialEditor;Layout.fillWidth:true
                        Accessible.name:"TCP 端口";inputMethodHints:Qt.ImhDigitsOnly
                        placeholderText:page.portDefault ? page.portDefault+"（协议默认）" : "设备监听端口，1–65535"
                    }
                    Small {
                        id:tcpFeedback;objectName:"devTcpHint";Layout.columnSpan:2;Layout.fillWidth:true;wrapMode:Text.Wrap
                        readonly property bool incomplete:!!page.tcpAddress.error && (!!hostField.text || !!page.originalEndpoint || !!tcpPortField.text)
                        text:incomplete ? page.tcpAddress.error : Endpoints.tcpHint(page.editingProtocol, hostField.text)
                        visible:!page.serialEditor && !!text;color:incomplete?page.theme.amber:page.theme.muted
                    }
                    Small {visible:page.serialEditor;text:"串口"}
                    RowLayout {visible:page.serialEditor;Layout.fillWidth:true
                        WorkbenchComboBox { theme:page.theme;id:portPicker;objectName:"devSerialPort";editable:true;Layout.fillWidth:true;model:page.serialPorts;Accessible.name:"串口名称"}
                        Action {text:"刷新";onClicked:page.refreshPorts(portPicker.editText)}
                    }
                    Small {visible:page.serialEditor;text:"串口参数"}
                    RowLayout {visible:page.serialEditor;Layout.fillWidth:true;spacing:4
                        WorkbenchComboBox { theme:page.theme;id:baudPicker;objectName:"devBaud";editable:true;Layout.fillWidth:true;Layout.minimumWidth:85;model:["1200","2400","4800","9600","19200","38400","57600","115200","230400","460800","921600"];Accessible.name:"波特率"}
                        WorkbenchComboBox { theme:page.theme;id:dataPicker;Layout.preferredWidth:50;model:["5","6","7","8"];Accessible.name:"数据位"}
                        WorkbenchComboBox { theme:page.theme;id:parityPicker;Layout.preferredWidth:54;model:["N","E","O","M","S"];Accessible.name:"校验位"}
                        WorkbenchComboBox { theme:page.theme;id:stopPicker;Layout.preferredWidth:58;model:["1","1.5","2"];Accessible.name:"停止位"}
                    }
                    Small {visible:!page.rawEditor;text:"站号"} Field {id:stationField;objectName:"devStation";visible:!page.rawEditor;Layout.fillWidth:true;Accessible.name:"站号"}
                    Small {text:"自动连接"}
                    WorkbenchCheckBox{id:autoLink;objectName:"devAutoConnect";theme:page.theme;text:"打开现场工程时连接此设备"}
                    Small {visible:!page.rawEditor;text:"字节序"} WorkbenchComboBox { theme:page.theme;id:orderField;objectName:"devByteOrder";visible:!page.rawEditor;model:["ABCD","BADC","CDAB","DCBA"];Layout.fillWidth:true;Accessible.name:"字节序"}
                    Small {visible:suggestOrder.visible;text:"协议建议"}
                    Action {id:suggestOrder;visible:!page.rawEditor && orderField.currentText!==page.defaultByteOrder(page.editingProtocol);text:"采用 "+page.defaultByteOrder(page.editingProtocol);onClicked:orderField.currentIndex=orderField.model.indexOf(page.defaultByteOrder(page.editingProtocol))}
                    Small {text:"超时 (ms)"} Field {id:timeoutField;objectName:"devTimeout";Layout.fillWidth:true;placeholderText:"2000";Accessible.name:"超时毫秒";validator:IntValidator{bottom:100;top:60000}}
                    Small {text:"最小 I/O 间隔 (ms)"} Field {id:intervalField;objectName:"devMinInterval";Layout.fillWidth:true;placeholderText:"默认：串口 15，TCP 0";Accessible.name:"最小 I/O 间隔毫秒";validator:IntValidator{bottom:0;top:2147483647}}
                    Small {visible:rackField.visible;text:"机架 / 槽位"}
                    RowLayout {visible:protocolPicker.currentText.startsWith("siemens");Layout.fillWidth:true
                        Field {id:rackField;Layout.fillWidth:true;Accessible.name:"机架";validator:IntValidator{bottom:0;top:7}}
                        Field {id:slotField;Layout.fillWidth:true;Accessible.name:"槽位";validator:IntValidator{bottom:0;top:31}}
                    }
                }
                RowLayout{visible:page.editorMode!=="edit";Layout.fillWidth:true
                    Small {Layout.fillWidth:true;text:page.editorMode==="export"?"设备配置 JSON":"粘贴或打开 JSON，相同设备 ID 将被更新"}
                    Action{visible:page.editorMode==="export";text:"Qt 格式";onClicked:page.transfer("export")}
                    Action{visible:page.editorMode==="export";text:"Web 格式";onClicked:page.exportWeb()}
                    Action{enabled:!!page.fileStore;text:page.editorMode==="export"?"保存文件":"选择文件";onClicked:page.editorMode==="export"?saveDevices.open():loadDevices.open()}
                }
                ScrollView {visible:page.editorMode!=="edit";Layout.fillWidth:true;Layout.preferredHeight:215;clip:true
                    TextArea {id:jsonField;readOnly:page.editorMode==="export";selectByMouse:true;wrapMode:TextEdit.WrapAnywhere;font.family:page.theme.mono;color:page.theme.ink;background:Rectangle{color:page.theme.recessed;border.color:page.theme.line}}
                }
                Small {visible:page.problem.length>0;Layout.fillWidth:true;text:page.problem;color:page.theme.red;wrapMode:Text.Wrap}
            }
            RowLayout {
                Layout.alignment:Qt.AlignRight
                Action {visible:page.editorMode==="edit" && page.editIndex>=0;text:"删除设备";theme:page.theme;danger:true;onClicked:{editor.close();page.removeRequested(page.editIndex)}}
                Action {text:page.editorMode==="export"?"关闭":"取消";onClicked:editor.close()}
                Action {visible:page.editorMode==="edit"&&!autoLink.checked;enabled:page.endpointReady;text:"保存并立即连接";onClicked:page.save(true)}
                Action {objectName:"devSave";visible:page.editorMode!=="export";enabled:page.endpointReady;text:page.editorMode==="import"?"导入配置":"保存配置";primary:true;onClicked:page.save()}
            }
        }
    }
}
