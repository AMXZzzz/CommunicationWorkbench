import QtQuick
import QtQuick.Controls

WorkbenchComboBox {
    id: control
    required property var options
    property string chosen: ""
    property string placeholder: "— 未选择 —"
    property bool optional: true
    property bool selectionValid: true
    // A group heading can supply the context. Keep full labels in the popup and accessibility tree.
    property string contextPrefix: ""
    signal picked(string key)
    readonly property var entries: optional ? [{key:"",label:placeholder}].concat(options) : options
    model:entries
    textRole:"label";valueRole:"key"
    currentIndex:selectionValid ? entries.findIndex(v=>String(v.key)===chosen) : -1
    displayText:entries[currentIndex]?.label ?? (chosen ? "失效引用 · "+chosen : placeholder)
    onActivated:index=>{if(entries[index]) picked(String(entries[index].key))}
    implicitHeight:30;implicitWidth:176
    font.family:theme.font;font.pixelSize:12
    leftPadding:8;rightPadding:24
    contentItem: Text {
        font: control.font
        text: control.currentIndex >= 0 && control.chosen && control.contextPrefix && control.displayText.startsWith(control.contextPrefix)
              ? control.displayText.slice(control.contextPrefix.length) : control.displayText
        color: control.chosen && control.currentIndex < 0 ? control.theme.amber : control.theme.ink
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
}
