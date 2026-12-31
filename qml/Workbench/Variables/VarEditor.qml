pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Templates
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/BindingCatalog.js" as Bindings

WorkbenchPopup {
    id: editor
    property string deviceName: ""
    property string editingKey: ""
    property string errorText: ""
    property bool canUseRaw: false
    property var deviceChoices: []
    property var runtime:null
    readonly property string protocol:deviceChoices[chosenDevice]?.protocol||""
    readonly property bool direct:!!runtime?.protocolOptions?.[protocol]?.direct
    readonly property var addressHint:!raw && runtime && typeof runtime.describeAddress==="function"
        ? runtime.describeAddress(protocol,addressInput.text) : ({})
    property var availability: null
    property int chosenDevice: 0
    property string chosenRoute:""
    function chooseDevice(index) {
        chosenDevice=index
        chosenRoute=deviceChoices[index]?Bindings.routeSignature(deviceChoices[index]):""
    }
    function routeUnchanged() {
        const device=deviceChoices[chosenDevice]
        return !!device && chosenRoute===Bindings.routeSignature(device)
    }
    property var original: ({})
    property var kinds: ["Bool", "Int16", "UInt16", "Int32", "UInt32", "Int64", "UInt64", "Float", "Double", "String", "Hex"]
    property bool raw: dataType.currentText === "自由协议"
    readonly property bool numeric: !raw && !["Bool","String","Hex","StringFp"].includes(dataType.currentText)
    readonly property bool templateSlot: !!original.templateId
    signal submitted(var fields)
    parent: Overlay.overlay
    anchors.centerIn: parent
    modal: true
    focus: true
    closePolicy: Popup.CloseOnEscape
    padding: 23
    width: Math.min(442, parent ? parent.width - 24 : 442)
    height: Math.min(content.implicitHeight + 46, parent ? parent.height - 24 : 520)
    background: Rectangle { color: editor.theme.surface; radius: 12; border.color: editor.theme.line }
    scrimColor: "#660F1C30"

    function showFor(entry, available, targetDevice) {
        chooseDevice(targetDevice !== undefined ? targetDevice : (entry ? entry.device : 0))
        targetPicker.currentIndex = chosenDevice
        original = entry || ({})
        editingKey = original.key || ""
        canUseRaw = available || original.kind === "自由协议"
        var targetKind = original.kind || "Int16"
        dataType.currentIndex = dataType.model.indexOf(targetKind)
        nameInput.text = original.name || ""
        addressInput.text = original.address || ""
        unitInput.text = original.unit || ""
        places.value = original.decimals || 0
        noteInput.text = original.note || ""
        lengthInput.text = String(original.byteLength || defaultLength(targetKind))
        accessPicker.currentIndex = Math.max(0,["RW","RO","WO"].indexOf(original.access || "RW"))
        periodInput.text = String(original.period || 200)
        pollInput.checked = !!original.poll
        rxStart.text = original.rxStart || ""
        rxEnd.text = entry ? (original.rxEnd || "") : "0D 0A"
        txStart.text = original.txStart || ""
        txEnd.text = original.txEnd || ""
        errorText = ""
        open()
        Qt.callLater(function() { nameInput.forceActiveFocus(); nameInput.selectAll() })
    }
    function defaultLength(kind) {
        if(kind==="自由协议")return 0
        if(kind==="Bool")return 1
        if(["Float","Int32","UInt32"].includes(kind))return 4
        if(["Int64","UInt64","Double"].includes(kind))return 8
        if(kind==="String" || kind==="Hex")return 16
        return kind==="StringFp"?32:2
    }
    function acceptForm() {
        var name = nameInput.text.trim()
        var address = addressInput.text.trim()
        var rate = Number(periodInput.text)
        if (!name) { errorText = "请填写变量名称"; nameInput.forceActiveFocus(); return }
        if (dataType.currentIndex<0) { errorText = "请为当前设备选择支持的数据类型"; dataType.forceActiveFocus(); return }
        if (!raw && !address) { errorText = "请填写变量地址"; addressInput.forceActiveFocus(); return }
        if (addressHint.invalid) { errorText = addressHint.text; addressInput.forceActiveFocus(); return }
        if (addressHint.registerBit !== undefined && dataType.currentText !== "Bool") {
            errorText = "保持寄存器位地址需要 Bool 类型"; dataType.forceActiveFocus(); return
        }
        if (!raw && accessPicker.currentIndex!==2 && (!periodInput.acceptableInput || rate < 1)) {
            errorText = "请输入大于零的轮询周期"; periodInput.forceActiveFocus(); return
        }
        if(lengthInput.visible && !lengthInput.acceptableInput){errorText="请填写当前类型允许的正整数字节数";return}
        if(chosenDevice<0 || !deviceChoices[chosenDevice]){errorText="请选择有效设备";return}
        if (raw) {
            var marks = [rxStart.text, rxEnd.text, txStart.text, txEnd.text]
            for (var i = 0; i < marks.length; ++i) {
                if (!marks[i] || /^text:/i.test(marks[i]) || /^(?:[0-9A-Fa-f]{2})+$/.test(marks[i].replace(/\s/g, ""))) continue
                errorText = "分隔符使用 HEX 字节或 text: 开头的文本"; return
            }
        }
        submitted({key: editingKey, device: chosenDevice, byteLength: lengthInput.visible ? Number(lengthInput.text) : defaultLength(dataType.currentText), access: raw ? "RAW" : ["RW","RO","WO"][accessPicker.currentIndex], name: name, kind: dataType.currentText, address: raw ? "" : address,
            unit: raw ? "" : unitInput.text.trim(), decimals:numeric ? places.value : 0, note:noteInput.text.trim(),
            period: raw || accessPicker.currentIndex === 2 ? 0 : rate, poll: !raw && accessPicker.currentIndex !== 2 && pollInput.checked,
            rxStart: rxStart.text, rxEnd: rxEnd.text, txStart: txStart.text, txEnd: txEnd.text})
    }
    component Caption: Text {
        color: editor.theme.muted
        font.family: editor.theme.font
        font.pixelSize: 12
    }
    contentItem: ColumnLayout {
        id: content
        spacing: 9
        RowLayout {
            Layout.fillWidth: true
            Text {
                Layout.fillWidth: true
                text: editor.editingKey ? "编辑变量" : "新增变量"
                font.family: editor.theme.font; font.pixelSize: 20; font.weight: Font.DemiBold; color: editor.theme.ink
            }
            VarAction { theme: editor.theme; text: "关闭"; plain: true; onClicked: editor.close() }
        }
        FormViewport {
            objectName:"variableFormScroll";Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0;spacing:content.spacing
            Caption { text: "所属设备" }
            WorkbenchComboBox { theme:editor.theme;
                id:targetPicker; objectName:"variableDevice";Layout.fillWidth:true;Layout.preferredHeight:32
                model:editor.deviceChoices; textRole:"label"
                displayText:editor.chosenDevice===-2?"请选择已配置的设备":currentText
                onActivated: function(index){ editor.chooseDevice(index); if(editor.availability)editor.canUseRaw=editor.availability(index,editor.editingKey) }
            }
            Caption { text: "变量名称" }
            VarInput { id: nameInput; objectName: "variableName"; theme: editor.theme; Layout.fillWidth: true; placeholderText: "输入变量名称" }
            RowLayout {
                Layout.fillWidth: true; spacing: 12
                ColumnLayout {
                    Layout.fillWidth: true; Layout.preferredWidth: 1; spacing: 6
                    Caption { text: "数据类型" }
                    WorkbenchComboBox { theme:editor.theme;
                        id: dataType; objectName: "variableType"; Layout.fillWidth: true; Layout.preferredHeight: 35
                        onActivated:{lengthInput.text=String(editor.defaultLength(currentText));places.value=0}
                        model: editor.direct?editor.kinds:editor.kinds.concat(editor.original.kind==="StringFp"?["StringFp"]:[],editor.canUseRaw&&!editor.templateSlot?["自由协议"]:[])
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true; Layout.preferredWidth: 1; spacing: 6
                    visible: !editor.raw
                    Caption { text: "地址" }
                    VarInput { id: addressInput; objectName: "variableAddress"; theme: editor.theme; Layout.fillWidth: true; font.family: editor.theme.mono
                        readonly property string protocol:editor.protocol
                        placeholderText:protocol.startsWith("modbus-")?"例如 400001 或 400001.3":protocol==="panasonic-mewtocol"?"例如 DT0 或 R100":
                            protocol==="mitsubishi-mc"?"例如 D100 或 M0":protocol==="omron-fins"?"例如 D100 或 D100.02":
                            protocol==="opc-ua"?"ns=2;s=Temperature":
                            protocol==="siemens-s7-200smart"?"例如 VW0 或 V0.0":protocol==="siemens-s7-1200"?"例如 DB1.DBW2 或 M0.0":"寄存器地址" }
                }
            }
            Caption {visible:!!editor.addressHint.text;Layout.fillWidth:true;wrapMode:Text.Wrap;text:editor.addressHint.text||"";color:editor.addressHint.warning?editor.theme.amber:editor.theme.muted}
            RowLayout {
                visible: !editor.raw; Layout.fillWidth: true; spacing: 12
                ColumnLayout {
                    Layout.fillWidth: true; Layout.preferredWidth: 1; spacing: 6
                    Caption { text: "单位" }
                    VarInput { id: unitInput; theme: editor.theme; Layout.fillWidth: true; placeholderText: "可留空" }
                }
                ColumnLayout {
                    Layout.fillWidth: true; Layout.preferredWidth: 1; spacing: 6
                    Caption { text: "轮询周期（ms）" }
                    VarInput { id: periodInput; theme: editor.theme; Layout.fillWidth: true; font.family: editor.theme.mono; validator: IntValidator { bottom: 1; top: 2147483647 } }
                }
            }
            RowLayout {
                Layout.fillWidth:true;visible:!editor.raw;spacing:10
                Caption{text:"权限"}
                WorkbenchComboBox{ theme:editor.theme;id:accessPicker;objectName:"variableAccess";enabled:!editor.templateSlot;model:["可读写","只读","只写"];Layout.fillWidth:true;Layout.preferredHeight:30}
                Caption{text:"小数位";visible:editor.numeric}
                WorkbenchSpinBox{id:places;theme:editor.theme;objectName:"variableDecimals";visible:editor.numeric;from:0;to:6;Layout.preferredWidth:98;Layout.preferredHeight:30}
                Caption{text:"字节数";visible:lengthInput.visible}
                VarInput{id:lengthInput;objectName:"variableBytes";visible:["String","Hex","StringFp"].includes(dataType.currentText);theme:editor.theme;Layout.preferredWidth:68;validator:IntValidator{bottom:1;top:dataType.currentText==="StringFp"?32767:65535}}
            }
            VarInput { id:noteInput;objectName:"variableNote";enabled:!editor.templateSlot;theme:editor.theme;Layout.fillWidth:true;placeholderText:editor.templateSlot?"备注由寄存器模板维护":"备注（可选）" }
            WorkbenchCheckBox {
                id: pollInput;theme:editor.theme;enabled:accessPicker.currentIndex!==2; visible: !editor.raw; text: "启用轮询"
            }
            GridLayout {
                visible: editor.raw; columns: 2; columnSpacing: 12; rowSpacing: 6; Layout.fillWidth: true
                Caption { text: "接收起始符" } Caption { text: "接收结束符" }
                VarInput { id: rxStart; theme: editor.theme; Layout.fillWidth: true; placeholderText: "无" }
                VarInput { id: rxEnd; theme: editor.theme; Layout.fillWidth: true; placeholderText: "无" }
                Caption { text: "发送起始符" } Caption { text: "发送结束符" }
                VarInput { id: txStart; theme: editor.theme; Layout.fillWidth: true; placeholderText: "无" }
                VarInput { id: txEnd; theme: editor.theme; Layout.fillWidth: true; placeholderText: "无" }
            }
            Text {
                visible: editor.errorText.length > 0; text: editor.errorText; color: editor.theme.red
                font.family: editor.theme.font; font.pixelSize: 12; Layout.fillWidth: true; wrapMode: Text.Wrap
            }
        }
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: editor.theme.line; Layout.topMargin: 5; Layout.bottomMargin: 2 }
        RowLayout {
            Layout.fillWidth: true; spacing: 8
            Item { Layout.fillWidth: true }
            VarAction { theme: editor.theme; text: "取消"; onClicked: editor.close() }
            VarAction { theme: editor.theme; text: "保存"; primary: true; onClicked: editor.acceptForm() }
        }
    }
}
