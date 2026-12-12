pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import Workbench.Templates
import Workbench.Models
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import "../Domain/WebExchange.js" as Exchange
import "../Domain/VariableImport.js" as Importer

WorkbenchPopup {
    id:tool
    property var fileStore:null
    Dialogs.FileDialog {id:loadRows;title:"导入变量 JSON";nameFilters:["变量 JSON (*.json)"]
        onAccepted:{const r=tool.fileStore.readText(selectedFile);if(r.error)tool.hint=r.error;else json.text=r.text}}
    Dialogs.FileDialog {id:saveRows;title:"导出变量 JSON";nameFilters:["变量 JSON (*.json)"];defaultSuffix:"json";fileMode:Dialogs.FileDialog.SaveFile
        onAccepted:tool.notify(tool.fileStore.writeText(selectedFile,json.text)||"变量表已导出")}
    required property var store
    required property var devices
    property string mode:""
    property string hint:""
    property var changes:[]
    signal notify(string message)
    parent:Overlay.overlay;anchors.centerIn:parent;modal:true;focus:true;closePolicy:Popup.CloseOnEscape
    padding:18;width:Math.min(550,parent?parent.width-24:550);height:Math.min(form.implicitHeight+36,parent?parent.height-24:600)
    background:Rectangle{color:tool.theme.surface;border.color:tool.theme.line;radius:9}
    scrimColor: "#88090E17"
    property string selectedRoute:""
    readonly property var routes:[{id:"",name:"全部设备"}].concat(devices.map(d=>({id:d.id,name:d.label||d.name})),
        Array.from(store.layout.orphans.keys()).filter(id=>id).map(id=>({id:id,name:id+"（残留）"})))
    readonly property string targetRoute:routes[scopePicker.currentIndex]?.id||""
    readonly property string importMode:importModes[importPicker.currentIndex]?.code||"append"
    readonly property var importModes:[{code:"append",name:"追加变量"}].concat(targetRoute?[{code:"route",name:"覆盖所选设备"}]:[],
        [{code:"all",name:"覆盖全部变量"},{code:"merge",name:"按 ID 更新"}])
    readonly property var importPlan:mode==="import" && json.text.trim()?planImport():null
    function openMode(value){
        mode=value;hint="";changes=[]
        scopePicker.currentIndex=Math.max(0,routes.findIndex(r=>r.id===selectedRoute))
        if(value==="export")exportRows(false)
        if(value==="import"){json.text="";importPicker.currentIndex=targetRoute?1:0}
        if(value==="rewrite"){regexMode.checked=false;find.text="";replacement.text="";preview()}
        open()
    }
    function exportRows(web){
        const rows=store.rows.map(r=>store.configOf(r))
        json.text=JSON.stringify(web?rows.map(Exchange.exportVariable):{schema:"communicationkernel.qt.variables.v1",variables:rows},null,2)
    }
    function preview(){
        if(mode!=="rewrite")return
        try{
            if(!find.text){changes=[];hint="";return}
            const expression=regexMode.checked?new RegExp(find.text,"g"):null
            const scope=store.rows.filter(r=>r.kind!=="自由协议" && (!targetRoute || r.deviceId===targetRoute))
            changes=scope.map(r=>({key:r.key,name:r.name,from:r.address,
                to:expression?r.address.replace(expression,replacement.text):r.address.split(find.text).join(replacement.text)})).filter(x=>x.from!==x.to)
            hint=changes.length?"":"当前范围没有匹配地址"
        }catch(err){hint="查找表达式无效 · "+err.message;changes=[]}
    }
    function planImport(){
        return Importer.planImport(store,devices,json.text,importMode,targetRoute)
    }
    function apply(){
        if(mode==="rewrite"){
            const edits=new Map(changes.map(x=>[x.key,x]))
            if(!store.commitRows(store.rows.map(r=>{const edit=edits.get(r.key);return edit && r.address===edit.from?store.revisedRow(r,{address:edit.to}):r}))) {hint=store.saveError;return}
            notify("已更新 "+edits.size+" 条地址")
            find.text="";replacement.text="";return
        }
        const plan=importPlan
        if(!plan || plan.error)return
        if(!store.commitRows(plan.rows)){hint=store.saveError;return}
        notify("已导入 "+plan.added+" 条，覆盖删除 "+plan.removed+" 条，跳过 "+plan.skipped+" 条")
        close()
    }
    component L:Text{textFormat:Text.PlainText;font.family:tool.theme.font;font.pixelSize:12;color:tool.theme.muted}
    contentItem:ColumnLayout {
        id:form;spacing:10
        RowLayout {
            Layout.fillWidth:true
            L{text:tool.mode==="export"?"导出变量 JSON":tool.mode==="import"?"导入变量 JSON":"批量改地址";color:tool.theme.ink;font.pixelSize:18;font.weight:Font.DemiBold;Layout.fillWidth:true}
            VarAction{theme:tool.theme;plain:true;text:"关闭";onClicked:tool.close()}
        }
        FormViewport {
            objectName:"bulkFormScroll";Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0;spacing:form.spacing
            RowLayout {visible:tool.mode==="export"||tool.mode==="import";Layout.fillWidth:true
                VarAction {visible:tool.mode==="import";enabled:!!tool.fileStore;theme:tool.theme;text:"选择文件";onClicked:loadRows.open()}
                VarAction {visible:tool.mode==="export";theme:tool.theme;text:"Qt 格式";onClicked:tool.openMode("export")}
                VarAction {visible:tool.mode==="export";theme:tool.theme;text:"Web 兼容格式";onClicked:tool.exportRows(true)}
                VarAction {visible:tool.mode==="export";enabled:!!tool.fileStore;theme:tool.theme;text:"保存文件";onClicked:saveRows.open()}
            }
            RowLayout {visible:tool.mode!=="export";Layout.fillWidth:true
                L{text:"设备范围"}
                WorkbenchComboBox{ theme:tool.theme;id:scopePicker;objectName:"bulkScope";Layout.fillWidth:true;model:tool.routes;textRole:"name";onCurrentIndexChanged:if(tool.visible)tool.preview()}
                WorkbenchComboBox{ theme:tool.theme;id:importPicker;objectName:"bulkImportMode";visible:tool.mode==="import";model:tool.importModes;textRole:"name"}
            }
            ColumnLayout {visible:tool.mode==="rewrite";Layout.fillWidth:true
                RowLayout{Layout.fillWidth:true;L{text:"查找内容";Layout.fillWidth:true}WorkbenchCheckBox{id:regexMode;theme:tool.theme;text:"使用正则表达式";onToggled:tool.preview()}}
                VarInput{id:find;objectName:"rewriteFind";theme:tool.theme;Layout.fillWidth:true;onTextChanged:tool.preview()}
                L{text:"替换为"}
                VarInput{id:replacement;objectName:"rewriteWith";theme:tool.theme;Layout.fillWidth:true;onTextChanged:tool.preview()}
                ScrollView{visible:tool.changes.length>0;Layout.fillWidth:true;Layout.preferredHeight:114;clip:true
                    TextArea{readOnly:true;selectByMouse:true;text:tool.changes.slice(0,200).map(x=>x.name+"    "+x.from+" → "+x.to).join("\n");color:tool.theme.ink}}
            }
            ScrollView{
                visible:tool.mode==="export"||tool.mode==="import";Layout.fillWidth:true;Layout.preferredHeight:220;clip:true
                TextArea{id:json;objectName:"variableJson";readOnly:tool.mode==="export";selectByMouse:true;wrapMode:TextEdit.Wrap;placeholderText:"粘贴本工具导出的变量 JSON";font.family:tool.theme.mono;font.pixelSize:12;color:tool.theme.ink;placeholderTextColor:tool.theme.muted;background:Rectangle{color:tool.theme.recessed;border.color:tool.theme.line;radius:5}}
            }
            L{visible:tool.hint!=="";text:tool.hint;color:tool.theme.amber;Layout.fillWidth:true;wrapMode:Text.Wrap}
            L{visible:!!tool.importPlan;Layout.fillWidth:true;wrapMode:Text.Wrap;text:tool.importPlan?.error||
                (tool.importPlan?"将导入 "+tool.importPlan.added+" 条、覆盖删除 "+tool.importPlan.removed+" 条，跳过其他设备 "+tool.importPlan.skipped+" 条。":"")}
        }
        RowLayout{
            Layout.fillWidth:true;Item{Layout.fillWidth:true}
            VarAction{theme:tool.theme;text:"取消";onClicked:tool.close()}
            VarAction{
                theme:tool.theme;primary:true;text:tool.mode==="export"?"复制 JSON":tool.mode==="rewrite"?"应用替换 ("+tool.changes.length+")":"导入"
                enabled:tool.mode==="rewrite"?tool.changes.length>0:tool.mode==="import"?!!tool.importPlan && !tool.importPlan.error:true
                onClicked:{if(tool.mode==="export"){json.selectAll();json.copy();tool.notify("已复制变量 JSON");tool.close()}else tool.apply()}
            }
        }
    }
}
