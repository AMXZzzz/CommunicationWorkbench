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
    property bool canConfigure:true
    property bool canOperate:true
    required property var theme
    property var devices: []
    property var protocols: runtime?.supportedProtocols||[]
    readonly property var profiles:runtime?.protocolOptions||({})
    readonly property var profile:profiles[editingProtocol]||({})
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
    readonly property bool modbusEditor:["modbus-tcp","modbus-rtu","modbus-ascii"].includes(editingProtocol)
    readonly property var editingMedia:profile.modes||["tcp"]
    property string originalEndpoint: ""
    readonly property bool serialEditor: editingMedia.length === 1 ? editingMedia[0] === "serial"
        : transportPicker.currentIndex === 1 || transportPicker.currentIndex === 0 && Endpoints.prefersSerial(profile, originalEndpoint)
    readonly property bool rawEditor: !!profile.raw
    readonly property string portDefault: Endpoints.defaultTcpPort(profile)
    readonly property var tcpAddress: Endpoints.tcpFields(profile, hostField.text, tcpPortField.text)
    readonly property bool endpointReady: editorMode !== "edit" || serialEditor || !tcpAddress.error
    signal selectDevice(int index)
    signal connectionRequested(var indices, bool online)
    signal removeRequested(int index)
    property var commitRecords:null
    signal updateDevices(var records)
    signal notify(string message)
    function focusSearch() { query.forceActiveFocus(); query.selectAll() }
    property string locatedId:""
    Timer {id:clearLocation;interval:4500;onTriggered:page.locatedId=""}
    function locateDevice(deviceId) {
        statusFilter="all"
        query.text=""
        locatedId=deviceId
        clearLocation.restart()
        Qt.callLater(function(){
            grid.forceLayout()
            const index=page.matching.findIndex(i=>page.devices[i]?.id===deviceId)
            if(index<0 || page.locatedId!==deviceId)return
            const y=content.y+grid.y+Math.floor(index/grid.columns)*(grid.cardHeight+grid.rowSpacing)
            body.cancelFlick()
            body.contentY=Math.max(0,Math.min(body.contentHeight-body.height,y-(body.height-grid.cardHeight)/2))
        })
    }
    property string statusFilter: "all"
    property string editorMode: ""
    property int editIndex: -1
    property string draftRouteId: ""
    property string draftSource: ""
    function checkDraft() {
        if(editIndex<0 || draftSource===Status.configKey(devices[editIndex]))return true
        problem="设备配置已变更，请重新打开编辑窗口"
        return false
    }
    property string problem: ""
    readonly property int onlineCount: devices.filter(d => d.online).length
    readonly property bool filtered: statusFilter!=="all" || !!query.text.trim()
    readonly property var toConnect: matching.filter(i=>Status.canConnect(devices[i]))
    readonly property var toDisconnect: matching.filter(i=>!Status.canConnect(devices[i]))
    readonly property int deviceCount: devices.length
    readonly property var allIndices: Array.from({length:deviceCount},(_,i)=>i)
    readonly property var lastMatch: ({indices:[]})
    readonly property var searched: {
        const term = query.text.trim().toLowerCase()
        if(!term)return allIndices
        return allIndices.filter(i => {
            const d = devices[i]
            return d && [d.name,d.protocol,d.endpoint,d.id].join(" ").toLowerCase().includes(term)
        })
    }
    readonly property var matching: {
        if(!filtered)return allIndices
        const indices=statusFilter==="all" ? searched : searched.filter(i => Status.code(devices[i])===statusFilter)
        const previous=lastMatch.indices
        if(indices.length===previous.length && indices.every((index,i)=>index===previous[i]))return previous
        lastMatch.indices=indices
        return indices
    }
    function changeConnection(indices,online) {
        if(!canOperate)return
        if(indices.length)connectionRequested(indices,online)
    }
    function edit(index) {
        if(!canConfigure)return
        editIndex=index; editorMode="edit"; problem=""
        const d=index>=0 ? devices[index] : {name:"",protocol:"modbus-tcp",endpoint:"",station:"1",order:"ABCD"}
        draftSource=Status.configKey(d)
        if(d.id)draftRouteId=d.id
        else do {draftRouteId=Math.floor(Math.random()*0x100000000).toString(16).padStart(8,"0")} while(devices.some(existing=>existing.id.toLowerCase()===draftRouteId))
        nameField.text=d.name
        originalEndpoint=String(d.endpoint || "")
        protocolPicker.currentIndex = protocols.indexOf(d.protocol)
        const transport=String(d.transport || "").toLowerCase()
        transportPicker.currentIndex=transport==="serial"?1:transport==="tcp"?2:0
        const tcp=Endpoints.splitTcpEndpoint(serialEditor ? "" : originalEndpoint,profile)
        hostField.text=tcp.host+tcp.path;tcpPortField.text=tcp.port
        const serial=serialEditor ? /^([^\s·,]+)(?:\s*[·, ]\s*(\d+)\s+([5-8])([NEOMS])(1\.5|1|2))?$/i.exec(originalEndpoint) : null
        refreshPorts(serial && !serial[1].includes(":") ? serial[1] : "")
        baudPicker.editText=serial?.[2] || "9600"
        dataPicker.currentIndex=dataPicker.model.indexOf(serial?.[3] || String(profile.bits||8))
        parityPicker.currentIndex=parityPicker.model.indexOf((serial?.[4] || "N").toUpperCase())
        stopPicker.currentIndex=stopPicker.model.indexOf(serial?.[5] || "1")
        rackField.text=String(d.rack ?? 0); slotField.text=String(d.slot ?? profile.slot ?? 0)
        stationField.text=String(d.station ?? "1")
        orderField.currentIndex=orderField.model.indexOf(String(d.order || defaultByteOrder(d.protocol)).toUpperCase())
        readGap.currentIndex=d.readGapRegisters||0
        bitMode.currentIndex=d.bitWriteMode==="rmw"?1:0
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
        return profiles[protocol]?.order || "ABCD"
    }
    function transfer(mode) {
        if(!canConfigure)return
        editorMode=mode; problem=""
        jsonField.text=mode==="export" ? JSON.stringify(devices.map(Status.configuration),null,2) : ""
        editor.open()
    }
    function exportWeb(){
        try{jsonField.text=JSON.stringify(devices.map(d=>Exchange.exportDevice(d,profiles)),null,2);problem=""}
        catch(e){problem=e.message}
    }
    function save(connectNow=false) {
        if(!canConfigure)return
        if(editorMode==="edit" && !checkDraft())return
        let records=devices.slice()
        if (editorMode==="import") {
            try {
                const incoming=JSON.parse(jsonField.text)
                if (!Array.isArray(incoming) || !incoming.length) throw Error("请提供包含设备的 JSON 数组")
                for (const row of incoming) {
                    const d=row && (row.RouteId || row.routeId)?Exchange.device(Exchange.fields(row),profiles):row
                    if (!d || typeof d.id!=="string" || !d.id.trim() || typeof d.name!=="string" || !d.name.trim() || typeof d.endpoint!=="string" || typeof d.protocol!=="string" || !d.protocol.trim()) throw Error("每条设备需有 ID、名称、协议和端点")
                    const idx=records.findIndex(row=>row.id===d.id)
                    const record={id:d.id,name:d.name,endpoint:d.endpoint,protocol:d.protocol,station:String(d.station ?? "—"),order:String(d.order ?? defaultByteOrder(d.protocol)).toUpperCase(),online:false,state:"未连接"}
                    if(profiles[d.protocol]?.direct)record.station="1"
                    if(profiles[d.protocol]?.opcUa)record.order="ABCD"
                    if(!orderField.model.includes(record.order)) throw Error("字节序应为 ABCD、BADC、CDAB 或 DCBA")
                    if(!protocols.includes(record.protocol)) throw Error("不支持的协议：" + record.protocol)
                    if(d.readGapRegisters!==undefined)record.readGapRegisters=d.readGapRegisters
                    if(d.bitWriteMode!==undefined)record.bitWriteMode=d.bitWriteMode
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
                    if(profiles[record.protocol]?.slot>=0) {record.rack=Number(d.rack ?? 0);record.slot=Number(d.slot ?? profiles[record.protocol].slot)}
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
                if(profile.fixedBits && Number(dataPicker.currentText)!==profile.bits){problem=protocol+" 需要 "+profile.bits+" 个数据位";return}
                endpoint=port+" · "+baud+" "+dataPicker.currentText+parityPicker.currentText+stopPicker.currentText
            } else if(tcpAddress.error) {problem=tcpAddress.error;return}
            if(!nameField.text.trim() || !endpoint || !protocol) { problem="请填写设备名称、协议和连接端点";return }
            let item = editIndex<0 ? {id:draftRouteId,online:false,state:"已暂停"} : Object.assign({},devices[editIndex])
            item.name=nameField.text.trim();item.protocol=protocol;item.endpoint=endpoint
            item.autoConnect=connectNow||autoLink.checked
            if(transportPicker.visible && transportPicker.currentIndex>0) item.transport=transportPicker.currentIndex===1?"serial":"tcp"
            else delete item.transport
            if(profile.slot>=0){
                if(!rackField.acceptableInput || !slotField.acceptableInput){problem="请填写有效的机架和槽位";return}
                item.rack=Number(rackField.text);item.slot=Number(slotField.text)
            }else{delete item.rack;delete item.slot}
            if(!rawEditor && !profile.opcUa && orderField.currentIndex<0){problem="请选择设备字节序";return}
            item.station=profile.direct ? "1" : rawEditor ? item.station ?? "—" : stationField.text.trim() || "—"
            item.order=profile.opcUa ? "ABCD" : rawEditor ? item.order || "ABCD" : orderField.currentText
            if(modbusEditor && readGap.currentIndex>0)item.readGapRegisters=readGap.currentIndex
            else delete item.readGapRegisters
            if(modbusEditor && bitMode.currentIndex===1)item.bitWriteMode="rmw"
            else delete item.bitWriteMode
            if(timeoutField.text.trim() && !timeoutField.acceptableInput){problem="超时应为 100–60000 毫秒";return}
            const ms=Number(timeoutField.text.trim() || 2000)
            if(ms===2000) delete item.timeoutMs; else item.timeoutMs=ms
            if(intervalField.text.trim()){
                if(!intervalField.acceptableInput){problem="最小 I/O 间隔需为非负整数";return}
                item.minIoIntervalMs=Number(intervalField.text)
            }else delete item.minIoIntervalMs
            if(editIndex<0) records.push(item); else records[editIndex]=item
        }
        if(commitRecords){
            const error=commitRecords(records)
            if(error){problem=error;return}
        }else updateDevices(records)
        editor.close();notify("设备配置已更新")
    }
    function slotColor(protocol) {
        return protocol.includes("siemens") ? "#4388EB" : protocol.includes("panasonic") ? "#A467EE" : protocol.includes("raw") || protocol.includes("ascii") ? "#15B695" : "#ECAA23"
    }
    component Label: Text { color:page.theme.ink;font.family:page.theme.font;font.pixelSize:13;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight }
    component Small: Label {font.pixelSize:12;color:page.theme.muted}
    component Action: VarAction {theme:page.theme}
    component Field: VarInput {theme:page.theme}
    function metric(value, decimals, suffix) {
        return Number.isFinite(value) && value >= 0 ? value.toFixed(decimals) + suffix : "—"
    }
    component LinkMetric: Column {
        id:metricCell
        required property string caption
        required property string value
        property bool warning:false
        Layout.fillWidth:true; Layout.preferredWidth:1
        Small { width:parent.width; height:17; text:metricCell.caption; horizontalAlignment:Text.AlignHCenter }
        Label {
            width:parent.width; height:19; horizontalAlignment:Text.AlignHCenter
            font.family:page.theme.mono; font.weight:Font.DemiBold
            text:metricCell.value; color:metricCell.warning?page.theme.amber:page.theme.ink
        }
    }
    component MetricDivider: Rectangle { implicitWidth:1; implicitHeight:26; color:page.theme.line }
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
                    Action {visible:page.canConfigure;text:"导出 JSON";onClicked:page.transfer("export")}
                    Action {visible:page.canConfigure;text:"导入 JSON";onClicked:page.transfer("import")}
                    Action {text:"变量配置";onClicked:page.selectDevice(-1)}
                    Action {objectName:"devConnectMatching";text:(page.filtered?"连接筛选设备":"连接设备")+"（"+page.toConnect.length+"）";enabled:page.canOperate && page.toConnect.length>0;onClicked:page.changeConnection(page.toConnect.slice(),true)}
                    Action {objectName:"devDisconnectMatching";text:(page.filtered?"断开筛选设备":"断开设备")+"（"+page.toDisconnect.length+"）";enabled:page.canOperate && page.toDisconnect.length>0;onClicked:page.changeConnection(page.toDisconnect.slice(),false)}
                }
                Action {objectName:"devAdd";visible:page.canConfigure;text:"＋ 添加设备";primary:true;onClicked:page.edit(-1)}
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
                    Field {id:query;objectName:"devSearch";clearable:true;Layout.preferredWidth:Math.min(240,page.width*.25);placeholderText:width<210?"名称 / IP / 协议":"设备名 / IP / 串口 / 协议 (Ctrl+F)";Accessible.name:"搜索设备"}
                    Row {
                        id:segments;spacing:4
                        Repeater {
                            model:Status.filters
                            delegate:AbstractButton {
                                id:f;required property string modelData
                                readonly property bool chosen: page.statusFilter === modelData
                                readonly property bool isAll: modelData === "all"
                                readonly property int count: isAll ? page.searched.length : page.searched.filter(i => Status.code(page.devices[i]) === modelData).length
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
                    Small {visible:page.filtered && page.width>950;text:"匹配 "+page.matching.length+" / "+page.deviceCount+" 台"}
                }
                Grid {
                    id:grid;width:content.width;columnSpacing:10;rowSpacing:10
                    columns:Math.max(1,Math.floor((width+columnSpacing)/(260+columnSpacing)))
                    readonly property real cardWidth:Math.min(308,Math.floor((width-(columns-1)*columnSpacing)/columns))
                    readonly property int cardHeight: 220
                    Repeater {
                        model:page.matching
                        delegate:Rectangle {
                            id:card;required property int modelData
                            objectName:"devCard"+modelData
                            readonly property var record:page.devices[modelData]
                            readonly property var link:page.runtime?.diagnostics?.[record?.id]
                            readonly property var stats:link?.frames?link:null
                            readonly property string statusCode:Status.code(record)
                            readonly property color statusInk:record.online?page.theme.okInk:statusCode==="error"?page.theme.red:statusCode==="offline"?page.theme.muted:page.theme.amber
                            width:grid.cardWidth;height:grid.cardHeight;radius:page.theme.panelRadius;color:page.theme.surface;clip:true
                            readonly property bool located:!!page.locatedId && record?.id===page.locatedId
                            border.color:located || cardHover.hovered ? page.theme.accentInk : page.theme.line
                            border.width:located ? 2 : page.theme.frameWidth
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
                                        readonly property var spec:page.profiles[card.record.protocol]||({})
                                        readonly property bool showOrder:!spec.raw && !spec.opcUa
                                        Small {text:parent.spec.opcUa?"会话":parent.spec.raw||parent.spec.direct?"传输方式":"站号"}
                                        Small {Layout.fillWidth:true;text:parent.spec.opcUa?"匿名 · 无加密":parent.spec.raw||parent.spec.direct?(parent.spec.modes[0]==="tcp"?"TCP 客户端":"串口"):card.record.station ?? "—";color:page.theme.ink;font.family:page.theme.mono}
                                        Small {visible:parent.showOrder;text:"字节序"}
                                        Small {visible:parent.showOrder;text:card.record.order ?? "—";color:page.theme.ink;font.family:page.theme.mono}
                                    }
                                    Item { width:1; height:5 }
                                    AbstractButton {
                                        id:summary
                                        objectName:"devDiagnostics"+card.modelData
                                        width:parent.width; height:70; padding:5; hoverEnabled:true
                                        readonly property string error:!card.record.online && card.record.lastError || ""
                                        readonly property string warning:card.link?.pulseWarning || error || card.link?.degraded || ""
                                        Accessible.name:card.record.name+" 通讯诊断"
                                        Accessible.description:warning
                                        ToolTip.visible:hovered && !!warning
                                        ToolTip.text:warning
                                        onClicked:{diagnostics.deviceId=card.record.id;diagnostics.open()}
                                        background:Rectangle {
                                            color:summary.down?page.theme.accentSoft:page.theme.recessed
                                            radius:page.theme.buttonRadius
                                            border.color:summary.hovered || summary.visualFocus?page.theme.accentInk:"transparent"
                                        }
                                        contentItem:Column {
                                            spacing:3
                                            RowLayout {
                                                width:parent.width; height:20; spacing:6
                                                Small {
                                                    Layout.fillWidth:true; Layout.leftMargin:4; textFormat:Text.PlainText; maximumLineCount:1
                                                    text:summary.warning || (card.stats?"通讯诊断":"通讯诊断 · 暂无采样")
                                                    color:card.link?.pulseWarning || summary.error?page.theme.red:card.link?.degraded?page.theme.amber:page.theme.muted
                                                }
                                                Small { Layout.rightMargin:4; text:"详情 ›"; color:page.theme.accentInk }
                                            }
                                            RowLayout {
                                                width:parent.width; spacing:0
                                                LinkMetric { caption:"RTT P95"; value:page.metric(card.stats?.p95,1," ms") }
                                                MetricDivider {}
                                                LinkMetric { caption:"超时率"; value:page.metric(card.stats?.timeoutRate,1,"%"); warning:card.stats?.timeoutRate>0 }
                                                MetricDivider {}
                                                LinkMetric { caption:"失败帧"; value:page.metric(card.stats?.errors,0,""); warning:card.stats?.errors>0 }
                                            }
                                        }
                                    }
                                }
                            }
                            RowLayout {
                                x:10;y:card.height-40;width:card.width-20;height:32;spacing:6
                                Action {objectName:"devConnection"+card.modelData;enabled:page.canOperate;Layout.fillWidth:true;Layout.preferredWidth:1;text:card.statusCode==="connecting"?"取消":card.statusCode==="reconnecting"?"停止重连":card.record.online?"断开":"连接";primary:Status.canConnect(card.record);onClicked:page.changeConnection([card.modelData],Status.canConnect(card.record))}
                                Action {objectName:"devEdit"+card.modelData;visible:page.canConfigure;Layout.fillWidth:true;Layout.preferredWidth:1;text:"编辑";onClicked:page.edit(card.modelData)}
                                Action {objectName:"devVars"+card.modelData;text:"变量";onClicked:page.selectDevice(card.modelData)}
                            }
                        }
                    }
                    Action {
                        objectName:"devAddTile";visible:page.canConfigure && !page.filtered;width:grid.cardWidth;height:grid.cardHeight
                        text:"＋  添加设备路由";Accessible.name:"添加设备路由";onClicked:page.edit(-1)
                    }
                }
                Row {
                    visible:(page.filtered || !page.canConfigure) && page.matching.length===0
                    spacing:12
                    Small {anchors.verticalCenter:parent.verticalCenter;text:page.filtered?"没有匹配的设备":"尚未配置设备"}
                    Action {objectName:"devResetFilters";visible:page.filtered;text:"清除筛选";onClicked:{page.statusFilter="all";query.clearSearch()}}
                }
            }
        }
    }
    component DiagnosticRow: RowLayout {
        id:row
        required property string caption
        required property string value
        Layout.fillWidth:true; spacing:12
        Small { text:row.caption; Layout.fillWidth:true }
        Label { text:row.value; font.family:page.theme.mono; font.weight:Font.DemiBold }
    }
    WorkbenchPopup {
        id:diagnostics
        objectName:"devDiagnosticsDialog"
        property string deviceId:""
        readonly property var device:page.devices.find(d=>d.id===deviceId)
        readonly property var link:device?page.runtime?.diagnostics?.[deviceId]:null
        readonly property var stats:link?.frames?link:null
        onClosed:deviceId=""
        theme:page.theme; parent:Overlay.overlay; anchors.centerIn:parent
        width:Math.min(380,parent?parent.width-32:380)
        height:Math.min(diagnosticForm.implicitHeight+32,parent?parent.height-16:500)
        modal:true; focus:true; padding:16
        background:Rectangle { radius:8; color:page.theme.surface; border.color:page.theme.borderStrong }
        contentItem:ColumnLayout {
            id:diagnosticForm
            spacing:12
            Label { Layout.fillWidth:true; textFormat:Text.PlainText; text:"通讯诊断 · "+(diagnostics.device?.name||"设备已移除"); font.pixelSize:16; font.weight:Font.DemiBold }
            FormViewport {
                Layout.fillWidth:true; Layout.fillHeight:true; Layout.minimumHeight:0; spacing:9
                Label { Layout.fillWidth:true; visible:!!text; text:diagnostics.link?.pulseWarning||""; textFormat:Text.PlainText; wrapMode:Text.Wrap; color:page.theme.red }
                Label { Layout.fillWidth:true; visible:!!text; text:!diagnostics.device?.online && diagnostics.device?.lastError || ""; textFormat:Text.PlainText; wrapMode:Text.Wrap; color:page.theme.red }
                Label { Layout.fillWidth:true; visible:!!text; text:diagnostics.link?.degraded||""; textFormat:Text.PlainText; wrapMode:Text.Wrap; color:page.theme.amber }
                Small { visible:!diagnostics.stats; text:"暂无采样" }
                ColumnLayout {
                    visible:!!diagnostics.stats; Layout.fillWidth:true; spacing:9
                    DiagnosticRow { caption:"RTT P50"; value:page.metric(diagnostics.stats?.p50,1," ms") }
                    DiagnosticRow { caption:"RTT P95"; value:page.metric(diagnostics.stats?.p95,1," ms") }
                    DiagnosticRow { caption:"平均排队"; value:page.metric(diagnostics.stats?.queueMs,1," ms") }
                    DiagnosticRow { caption:"最长排队"; value:page.metric(diagnostics.stats?.maxQueueMs,0," ms") }
                    Rectangle { Layout.fillWidth:true; implicitHeight:1; color:page.theme.line }
                    DiagnosticRow { caption:"帧率"; value:page.metric(diagnostics.stats?.fps,1," 帧/s") }
                    DiagnosticRow { caption:"寄存器吞吐"; value:page.metric(diagnostics.stats?.rps,1," 寄存器/s") }
                    DiagnosticRow { caption:"合并节省"; value:page.metric(diagnostics.stats?.mergeRate,0,"%") }
                    Rectangle { Layout.fillWidth:true; implicitHeight:1; color:page.theme.line }
                    DiagnosticRow { caption:"超时率"; value:page.metric(diagnostics.stats?.timeoutRate,1,"%") }
                    DiagnosticRow { caption:"失败 / 总帧"; value:page.metric(diagnostics.stats?.errors,0,"")+" / "+page.metric(diagnostics.stats?.frames,0," 帧") }
                }
            }
            Action { Layout.alignment:Qt.AlignRight; text:"关闭"; onClicked:diagnostics.close() }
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
                            bitMode.currentIndex=0
                            orderField.currentIndex=orderField.model.indexOf(page.defaultByteOrder(currentText))
                            if(page.profile.slot>=0){rackField.text="0";slotField.text=String(page.profile.slot)}
                            if(page.editingMedia.includes("serial"))
                                dataPicker.currentIndex=dataPicker.model.indexOf(String(page.profile.bits))
                        }}
                    Small {visible:transportPicker.visible;text:"传输方式"}
                    WorkbenchComboBox { theme:page.theme;id:transportPicker;objectName:"devTransport";Layout.fillWidth:true
                        visible:page.editingMedia.length>1
                        model:["按端点自动识别","串口","TCP"];Accessible.name:"传输方式"}
                    Small {visible:!page.serialEditor;text:page.profile.opcUa?"主机及路径":"设备 IP / 主机名"}
                    Field {
                        id:hostField;objectName:"devHost";visible:!page.serialEditor;Layout.fillWidth:true
                        Accessible.name:page.profile.opcUa?"主机及路径":"设备 IP 或主机名";placeholderText:page.profile.opcUa?"例如 192.168.1.50/UA/Line":"例如 192.168.1.50 或 scanner.local"
                        onEditingFinished:{
                            const pasted=Endpoints.splitTcpEndpoint(text,page.profile)
                            if(pasted.port && !page.tcpAddress.error){tcpPortField.text=pasted.port;text=pasted.host+pasted.path}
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
                        text:incomplete ? page.tcpAddress.error : Endpoints.tcpHint(page.profile, hostField.text)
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
                    Small {visible:stationField.visible;text:"站号"} Field {id:stationField;objectName:"devStation";visible:!page.rawEditor && !page.profile.direct;Layout.fillWidth:true;Accessible.name:"站号"}
                    Small {text:"自动连接"}
                    WorkbenchCheckBox{id:autoLink;objectName:"devAutoConnect";theme:page.theme;text:"打开现场工程时连接此设备"}
                    Small {visible:orderField.visible;text:"字节序"} WorkbenchComboBox { theme:page.theme;id:orderField;objectName:"devByteOrder";visible:!page.rawEditor && !page.profile.opcUa;model:["ABCD","BADC","CDAB","DCBA"];Layout.fillWidth:true;Accessible.name:"字节序"}
                    Small {visible:suggestOrder.visible;text:"协议建议"}
                    Action {id:suggestOrder;visible:orderField.visible && orderField.currentText!==page.defaultByteOrder(page.editingProtocol);text:"采用 "+page.defaultByteOrder(page.editingProtocol);onClicked:orderField.currentIndex=orderField.model.indexOf(page.defaultByteOrder(page.editingProtocol))}
                    Small {visible:page.modbusEditor;text:"寄存器位写入"}
                    WorkbenchComboBox {
                        id:bitMode;objectName:"devBitWriteMode";theme:page.theme;Layout.fillWidth:true
                        visible:page.modbusEditor;Accessible.name:"寄存器位写入方式"
                        model:["FC22 掩码写（默认）","FC03 + FC06 读改写"]
                    }
                    Small {
                        objectName:"devBitWriteWarning";visible:page.modbusEditor && bitMode.currentIndex===1
                        Layout.columnSpan:2;Layout.fillWidth:true;wrapMode:Text.Wrap;elide:Text.ElideNone
                        text:"仅用于可读写的保持寄存器位。写前两次读值不同会取消。读写分两步，请勿与其他上位机同时写同一命令字。"
                    }
                    Small {visible:page.modbusEditor;text:"轮询合并"}
                    WorkbenchComboBox {id:readGap;theme:page.theme;visible:page.modbusEditor;Layout.fillWidth:true;objectName:"devReadGap"
                        model:["仅连续地址","允许跨 1 个可读寄存器","允许跨 2 个可读寄存器"];Accessible.name:"跨空址合并"}
                    Small {text:"超时 (ms)"} Field {id:timeoutField;objectName:"devTimeout";Layout.fillWidth:true;placeholderText:"2000";Accessible.name:"超时毫秒";validator:IntValidator{bottom:100;top:60000}}
                    Small {text:"最小 I/O 间隔 (ms)"} Field {id:intervalField;objectName:"devMinInterval";Layout.fillWidth:true;placeholderText:"默认：串口 15，TCP 0";Accessible.name:"最小 I/O 间隔毫秒";validator:IntValidator{bottom:0;top:2147483647}}
                    Small {visible:rackField.visible;text:"机架 / 槽位"}
                    RowLayout {visible:page.profile.slot>=0;Layout.fillWidth:true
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
                Action {visible:page.editorMode==="edit" && page.editIndex>=0;text:"删除设备";theme:page.theme;danger:true;onClicked:if(page.checkDraft()){editor.close();page.removeRequested(page.editIndex)}}
                Action {text:page.editorMode==="export"?"关闭":"取消";onClicked:editor.close()}
                Action {visible:page.editorMode==="edit"&&!autoLink.checked;enabled:page.endpointReady;text:"保存并立即连接";onClicked:page.save(true)}
                Action {objectName:"devSave";visible:page.editorMode!=="export";enabled:page.endpointReady;text:page.editorMode==="import"?"导入配置":"保存配置";primary:true;onClicked:page.save()}
            }
        }
    }
}
