pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Dialogs as Dialogs
import "../Domain/TemplateCatalog.js" as Catalog
import "../Domain/WebExchange.js" as Exchange

Item {
    id:root
    required property var theme
    property var fileStore:null
    property var variableRows:[]
    property string projectPath:""
    signal notify(string message)
    signal applyTemplate(string templateId)
    property int selected:0
    property var records:[]
    property var commitRecords:null
    function publish(next){
        if(!commitRecords){records=next;return true}
        error=commitRecords(next)
        if(error)notify(error)
        return !error
    }
    readonly property var library:Catalog.normalize(records)
    readonly property int count:records.length
    readonly property var current:library[selected]||({id:"",name:"尚无模板",baseId:"",includes:[],points:[]})
    readonly property var resolved:Catalog.resolve(library,current.id)
    readonly property var slots:resolved.slots
    readonly property var entries:library.map(r=>{
        const defined=Catalog.resolve(library,r.id)
        const names=defined.slots.slice(0,4).map(s=>s.name).join(" / ")
        return {name:r.name,sub:defined.error || (names?names+(defined.slots.length>4?" … 共 "+defined.slots.length+" 项":""):"空模板")}
    })
    readonly property int usedBy: {
        if(!current.id)return 0
        return new Set(variableRows.filter(r=>r.templateId===current.id || (!r.templateId&&r.templateName===current.name))
            .map(r=>r.deviceId||String(r.device))).size
    }
    readonly property var candidates:library.filter(t=>t.id!==current.id&&!current.includes.includes(t.id)&&Catalog.canInherit(library,current.id,t.id))
    function changeInclude(id,add) {
        const next=Catalog.normalize(records),owner=next.find(t=>t.id===current.id)
        if(!owner || (add && !candidates.some(t=>t.id===id)))return
        owner.includes=add?owner.includes.concat(id):owner.includes.filter(i=>i!==id)
        owner.baseId=owner.includes[0]||""
        if(!publish(next))return
    }
    readonly property int ownBytes:current.points.reduce((sum,p)=>sum+p[2],0)
    readonly property int fullBytes:slots.reduce((sum,p)=>sum+p.byteLength,0)
    property string editMode:""
    property string ownerId:""
    property string localSlotId:""
    property string baseId:""
    property var includedIds:[]
    property string type:"Int16"
    property string perm:"RO"
    property string error:""
    property string removingTemplate:""
    property string removingSlot:""
    function askRemove(slot) {
        if(slot && slot.ownerId!==current.id)return
        removingTemplate=current.id
        removingSlot=slot?.localId||""
        removeDialog.title=slot?"删除功能槽「"+slot.name+"」？":"删除模板「"+current.name+"」？"
        removeDialog.open()
    }
    function confirmRemove() {
        let next=Catalog.normalize(records)
        if(removingSlot) {
            const owner=next.find(t=>t.id===removingTemplate)
            if(owner)owner.points=owner.points.filter(p=>p[6]!==removingSlot)
        } else {
            next=Catalog.removeTemplates(records,[removingTemplate])
        }
        if(!publish(next))return
        selected=Math.max(0,Math.min(selected,next.length-1))
        notify(removingSlot?"已删除功能槽":"已删除模板")
    }
    WorkbenchDialog { theme:root.theme;
        id:removeDialog;parent:Overlay.overlay;anchors.centerIn:parent;modal:true
        width:Math.min(410,parent?parent.width-32:410)
        contentItem:Label {text:root.removingSlot?"已生成的设备点位会保留到下次同步。":
            "已套用该模板的变量会保留。可在变量配置中解除模板，或同步其他模板。";wrapMode:Text.Wrap}
        standardButtons:Dialog.Ok|Dialog.Cancel
        onAboutToShow:{standardButton(Dialog.Ok).text="确认删除";standardButton(Dialog.Cancel).text="取消"}
        onAccepted:root.confirmRemove()
    }
    readonly property bool slotEditor:editMode==="newSlot" || editMode==="editSlot"
    function edit(mode,slot){
        if(slot && slot.ownerId!==current.id)return
        editMode=mode;error="";ownerId=slot?slot.ownerId:current.id;localSlotId=slot?slot.localId:""
        nameField.text=slot?slot.name:mode==="edit"?current.name:""
        baseId=mode==="edit"?current.baseId:""
        includedIds=mode==="edit"?current.includes.slice():[]
        decimals.value=slot?.decimals||0
        type=slot?slot.kind:"Int16";perm=slot?slot.access:"RO";byteField.text=String(slot?.byteLength||16)
        address.text=slot?.address||"";description.text=slot?.description||""
        editor.open()
    }
    function accept(){
        const name=nameField.text.trim()
        if(!name){error=slotEditor?"请输入功能名称":"请输入模板名称";return}
        const list=Catalog.normalize(records)
        if(slotEditor){
            const t=list.find(r=>r.id===ownerId);if(!t){error="模板已移除";return}
            if(t.points.some(p=>p[0].toLowerCase()===name.toLowerCase()&&p[6]!==localSlotId)){error="该模板已有同名功能";return}
            const bytes=Catalog.lengths[type]||Number(byteField.text)
            if(!Number.isInteger(bytes)||bytes<1||bytes>Catalog.byteLimit(type)){error="字节数范围为 1 到 "+Catalog.byteLimit(type);return}
            const p=[name,type,bytes,Catalog.accessLabels[perm],description.text.trim(),address.text.trim(),localSlotId||Catalog.uid("slot"),decimals.visible?decimals.value:0]
            if(localSlotId)t.points=t.points.map(old=>old[6]===localSlotId?p:old)
            else t.points.push(p)
        }else{
            if(list.some(t=>t.name.toLowerCase()===name.toLowerCase()&&(editMode==="new"||t.id!==ownerId))){error="模板名称重复";return}
            if(editMode==="new"){ownerId=Catalog.uid("template");list.push({id:ownerId,name:name,baseId:includedIds[0]||"",includes:includedIds.slice(),points:[]})}
            else {const t=list.find(r=>r.id===ownerId);if(!t){error="模板已移除";return};t.name=name;t.includes=includedIds.slice();t.baseId=t.includes[0]||""}
        }
        for(const t of list) {
            if(t.id!==ownerId && Catalog.canInherit(list,ownerId,t.id))continue
            const check=Catalog.resolve(list,t.id)
            if(check.error){error=check.error;return}
        }
        if(!publish(list))return
        if(editMode==="new")selected=list.findIndex(t=>t.id===ownerId)
        editor.close();notify(slotEditor?"功能槽已保存":"模板已保存")
    }
    component Label:BenchText{theme:root.theme}
    function importLibrary(text){
        const incoming=Exchange.parseTemplatePack(text), all=new Map(library.map(t=>[t.id,t]))
        for(const t of incoming)all.set(t.id,t)
        const next=Array.from(all.values())
        // A template and its parents can arrive in separate files. Resolve again after each import.
        // The sync action stays unavailable until the selected graph is complete.
        for(const t of next){const issue=Catalog.resolve(next,t.id,true).error;if(issue)throw Error(issue)}
        const invalid=next.filter(t=>Catalog.resolve(next,t.id).error)
        if(!publish(next))return
        notify("已导入 "+incoming.length+" 套模板"+(invalid.length?" · "+invalid.length+" 套引用待修复":""))
    }
    Dialogs.FileDialog {
        id:loadTemplates;title:"导入模板";nameFilters:["模板 JSON (*.json)"]
        onAccepted:{const r=root.fileStore.readText(selectedFile);try{if(r.error)throw Error(r.error);root.importLibrary(r.text)}catch(e){root.notify("导入失败 · "+e.message)}}
    }
    Dialogs.FileDialog {
        id:saveTemplates;title:"导出模板";nameFilters:["模板 JSON (*.json)"];defaultSuffix:"json";fileMode:Dialogs.FileDialog.SaveFile
        onAccepted:root.notify(root.fileStore.writeText(selectedFile,exportJson.text)||"已导出模板库")
    }
    WorkbenchDialog { theme:root.theme;
        id:exportDialog;title:"导出模板 JSON";parent:Overlay.overlay;anchors.centerIn:parent;modal:true
        width:Math.min(640,parent?parent.width-40:640);height:Math.min(410,parent?parent.height-40:410)
        function show(){exportJson.text=JSON.stringify(Exchange.exportTemplates(root.records),null,2);open()}
        contentItem:ColumnLayout {
            ScrollView {Layout.fillHeight:true;Layout.fillWidth:true
                TextArea{id:exportJson;objectName:"templateExportText";readOnly:true;selectByMouse:true;wrapMode:TextEdit.WrapAnywhere;font.family:root.theme.mono}}
            RowLayout {Layout.fillWidth:true
                Label{Layout.fillWidth:true;secondary:true;text:exportJson.length+" 个字符"}
                ButtonItem{text:"复制";onClicked:{exportJson.selectAll();exportJson.copy();root.notify("模板 JSON 已复制")}}
                ButtonItem{text:"保存文件";primary:true;enabled:!!root.fileStore;onClicked:saveTemplates.open()}
                ButtonItem{text:"关闭";onClicked:exportDialog.close()}
            }
        }
    }
    component ButtonItem:ShellButton{theme:root.theme}
    component Input:VarInput{theme:root.theme;Layout.fillWidth:true}
    component Pick:LineChoice{theme:root.theme;Layout.fillWidth:true;Layout.minimumWidth:80}
    ColumnLayout{
        anchors.fill:parent;spacing:0
        BenchToolbar{
            theme:root.theme;title:"寄存器模板";Layout.fillWidth:true
            ButtonItem{objectName:"newTemplate";visible:root.count>0;text:"＋ 新建模板";onClicked:root.edit("new")}
            ButtonItem{visible:root.count>0;text:"导入模板";enabled:!!root.fileStore;onClicked:loadTemplates.open()}
            ButtonItem{text:"导出模板";objectName:"exportTemplateLibrary";visible:root.count>0;enabled:root.count>0;onClicked:exportDialog.show()}
            Item{Layout.fillWidth:true}Label{secondary:true;text:root.count+" 套模板"}
        }
        BenchPanel {
            id:emptyPanel
            objectName:"templateEmpty";visible:!root.count;theme:root.theme
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:14
            ColumnLayout {
                anchors.centerIn:parent;spacing:12;width:Math.min(440,parent.width-32)
                BenchEmptyState {
                    objectName:"templateEmptyState"
                    Layout.fillWidth:true;theme:root.theme;glyph:"templates";compact:emptyPanel.height<235
                    title:"还没有寄存器模板"
                    hint:"保存变量名称、地址和类型，添加同型号设备时即可复用。"
                }
                RowLayout {
                    Layout.alignment:Qt.AlignHCenter;spacing:10
                    ButtonItem {objectName:"createFirstTemplate";text:"新建模板";primary:true;onClicked:root.edit("new")}
                    ButtonItem {visible:!!root.fileStore;text:"导入已有模板";onClicked:loadTemplates.open()}
                }
            }
        }
        GridLayout{
            visible:root.count>0
            Layout.fillWidth:true;Layout.fillHeight:true;Layout.margins:14;columns:root.width<800?1:2;rowSpacing:6;columnSpacing:13
            BenchList{theme:root.theme;heading:"模板库";entries:root.entries;selectedIndex:root.selected;onPicked:index=>root.selected=index;compact:root.width<800;Layout.fillWidth:compact;Layout.preferredWidth:root.width>=1000?220:156;Layout.fillHeight:!compact}
            BenchPanel{
                theme:root.theme;Layout.fillWidth:true;Layout.fillHeight:true
                ColumnLayout{
                    anchors.fill:parent;anchors.margins:1;spacing:0
                    Rectangle{
                        Layout.fillWidth:true;implicitHeight:54;color:root.theme.elevated
                        RowLayout{
                            anchors.fill:parent;anchors.leftMargin:13;anchors.rightMargin:13
                            ColumnLayout {Layout.fillWidth:true;spacing:1
                                Label{Layout.fillWidth:true;text:root.current.name;font.pixelSize:15;font.bold:true}
                                Label{visible:!!root.current.id;Layout.fillWidth:true;text:root.current.id;code:true;secondary:true;font.pixelSize:10}}
                            Label{visible:!!root.count;secondary:true;text:root.usedBy?"被 "+root.usedBy+" 台设备使用":"尚未被设备使用"}
                            ButtonItem{text:"编辑模板";enabled:root.count>0;onClicked:root.edit("edit")}
                            ButtonItem{text:"删除模板";enabled:root.count>0;onClicked:root.askRemove(null)}
                            ButtonItem{objectName:"applyTemplateFromLibrary";text:"同步到变量表";primary:true;enabled:root.slots.length>0&&!root.resolved.error;onClicked:root.applyTemplate(root.current.id)}
                        }
                    }
                    RowLayout{
                        Layout.fillWidth:true;Layout.margins:12;spacing:6
                        Repeater{
                            model:[["自有功能",root.current.points.length],["继承功能",root.slots.filter(s=>s.ownerId!==root.current.id).length],["自有字节",root.ownBytes+" B"],["合计字节",root.fullBytes+" B"],["引用模板",root.current.includes.length]]
                            Rectangle{id:metric;required property var modelData;Layout.fillWidth:true;Layout.preferredWidth:1;implicitHeight:55;color:root.theme.elevated;radius:4
                                Column{x:10;anchors.verticalCenter:parent.verticalCenter;spacing:2;Label{secondary:true;text:metric.modelData[0]}Label{code:true;text:String(metric.modelData[1]);font.pixelSize:16;font.bold:true}}
                            }
                        }
                    }
                    Flow {
                        visible:root.count>0;Layout.fillWidth:true;Layout.leftMargin:12;Layout.rightMargin:12;Layout.bottomMargin:6
                        spacing:5
                        Repeater {model:root.current.includes
                            ButtonItem {required property string modelData;text:(root.library.find(t=>t.id===modelData)?.name||modelData)+"  ×"
                                Accessible.name:"移除引用 "+text;onClicked:root.changeInclude(modelData,false)}}
                        LineChoice {visible:root.candidates.length>0;width:140;theme:root.theme;chosen:"";placeholder:"＋ 添加引用";optional:false
                            options:root.candidates.map(t=>({key:t.id,label:t.name+"（"+Catalog.resolve(root.library,t.id).slots.length+" 项）"}))
                            onPicked:key=>root.changeInclude(key,true)}
                        Label {visible:root.candidates.length===0;secondary:true;text:root.library.length<2?"暂无其他模板可引用":"其他模板已被引用或会产生循环引用"}
                    }
                    Rectangle{
                        Layout.fillWidth:true;implicitHeight:32;color:root.theme.recessed
                        RowLayout{
                            anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:12;spacing:6
                            Label{secondary:true;Layout.fillWidth:true;Layout.preferredWidth:105;text:"功能名称"}
                            Label{secondary:true;Layout.preferredWidth:54;text:"类型"}
                            Label{secondary:true;Layout.preferredWidth:30;text:"字节"}
                            Label{secondary:true;Layout.preferredWidth:30;text:"小数"}
                            Label{secondary:true;Layout.preferredWidth:45;text:"权限"}
                            Label{secondary:true;Layout.preferredWidth:root.width>950?94:70;text:"默认地址"}
                            Label{secondary:true;visible:root.width>970;Layout.fillWidth:true;Layout.preferredWidth:100;text:"说明"}
                            Label{secondary:true;Layout.preferredWidth:65;text:"来源"}Item{Layout.minimumWidth:108;Layout.maximumWidth:108}
                        }
                    }
                    ListView{
                        id:rows;Layout.fillWidth:true;Layout.fillHeight:true;clip:true;model:root.slots;ScrollBar.vertical:ScrollBar{}
                        delegate:Rectangle{
                            id:r;required property var modelData;required property int index
                            width:rows.width;height:43;color:root.theme.surface
                            Rectangle{anchors.bottom:parent.bottom;width:parent.width;height:1;color:root.theme.line}
                            RowLayout{
                                anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:12;spacing:6
                                Label{Layout.fillWidth:true;Layout.preferredWidth:105;text:r.modelData.name;font.weight:Font.DemiBold}
                                Label{Layout.preferredWidth:54;code:true;color:root.theme.accentInk;text:r.modelData.kind}
                                Label{Layout.preferredWidth:30;code:true;text:String(r.modelData.byteLength)}
                                Label{Layout.preferredWidth:30;code:true;text:String(r.modelData.decimals||"—")}
                                Label{Layout.preferredWidth:45;text:Catalog.accessLabels[r.modelData.access]}
                                Label{Layout.preferredWidth:root.width>950?94:70;code:true;text:r.modelData.address||"—"}
                                Label{visible:root.width>970;Layout.fillWidth:true;Layout.preferredWidth:100;secondary:true;text:r.modelData.description}
                                Label{Layout.preferredWidth:65;secondary:true;text:r.modelData.ownerId===root.current.id?"自有":r.modelData.ownerName}
                                RowLayout {Layout.minimumWidth:108;Layout.maximumWidth:108;spacing:4
                                    ButtonItem{objectName:"editSlot"+r.index;visible:r.modelData.ownerId===root.current.id;Layout.fillWidth:true;text:"编辑";onClicked:root.edit("editSlot",r.modelData)}
                                    ButtonItem{visible:r.modelData.ownerId===root.current.id;Layout.fillWidth:true;text:"删除";onClicked:root.askRemove(r.modelData)}
                                    ButtonItem{visible:r.modelData.ownerId!==root.current.id;Layout.fillWidth:true;text:"查看来源";onClicked:root.selected=root.library.findIndex(t=>t.id===r.modelData.ownerId)}
                                }
                            }
                        }
                        Label{anchors.centerIn:parent;visible:!rows.count;secondary:true;text:root.resolved.error||"点击「添加功能槽」定义变量，或引用已有模板"}
                    }
                    Rectangle{
                        Layout.fillWidth:true;implicitHeight:47;color:root.theme.elevated
                        RowLayout{anchors.fill:parent;anchors.leftMargin:12;anchors.rightMargin:12
                            Label{Layout.fillWidth:true;secondary:true;text:root.current.id&&root.resolved.error?root.resolved.error:
                                root.projectPath||"合计 "+root.slots.length+" 个功能";elide:Text.ElideMiddle
                                HoverHandler{id:footerHover}ToolTip.visible:footerHover.hovered&&!!root.projectPath;ToolTip.text:root.projectPath}
                            ButtonItem{objectName:"newSlot";text:"＋ 添加功能槽";enabled:root.count>0;onClicked:root.edit("newSlot")}
                        }
                    }
                }
            }
        }
    }
    WorkbenchPopup {
        theme: root.theme
        id:editor;objectName:"templateEditor";parent:Overlay.overlay;anchors.centerIn:parent;width:Math.min(425,parent?parent.width-24:425);height:Math.min(content.implicitHeight+36,parent?parent.height-16:600)
        padding:18;modal:true;focus:true;closePolicy:Popup.CloseOnEscape
        onAboutToShow:{nameField.forceActiveFocus();nameField.selectAll()}
        background:Rectangle{color:root.theme.surface;radius:7;border.color:root.theme.borderStrong}
        contentItem:ColumnLayout{
            id:content;spacing:8
            Label{text:({new:"新建模板",edit:"编辑模板",newSlot:"添加功能槽",editSlot:"编辑功能槽"})[root.editMode]||"";font.pixelSize:16;font.bold:true}
            FormViewport {
                objectName:"templateFormScroll";Layout.fillWidth:true;Layout.fillHeight:true;Layout.minimumHeight:0;spacing:content.spacing
                Label{visible:root.slotEditor;secondary:true;text:"所属模板 · "+(root.library.find(t=>t.id===root.ownerId)?.name||"")}
                Label{secondary:true;text:root.slotEditor?"功能名称":"模板名称"}
                Input{id:nameField;objectName:"templateNameInput"}
                Label{visible:!root.slotEditor;secondary:true;text:"继承模板"}
                Flow {visible:!root.slotEditor;Layout.fillWidth:true;spacing:5
                    Repeater {model:root.includedIds;delegate:ButtonItem {required property string modelData;text:(root.library.find(t=>t.id===modelData)?.name||modelData)+" ×";onClicked:root.includedIds=root.includedIds.filter(k=>k!==modelData)}}
                }
                Pick{visible:!root.slotEditor;objectName:"baseTemplatePick";placeholder:"选择要引用的模板";options:root.library.filter(t=>!root.includedIds.includes(t.id)&&(root.editMode==="new"||Catalog.canInherit(root.library,root.ownerId,t.id))).map(t=>({key:t.id,label:t.name}));chosen:"";onPicked:key=>{if(key)root.includedIds=root.includedIds.concat([key])}}
                RowLayout{
                    visible:root.slotEditor;Layout.fillWidth:true
                    Pick{objectName:"slotKind";optional:false;options:Catalog.availableKinds(root.type).map(k=>({key:k,label:k}));chosen:root.type;onPicked:key=>root.type=key}
                    Pick{objectName:"slotAccess";optional:false;options:["RO","RW","WO"].map(k=>({key:k,label:Catalog.accessLabels[k]}));chosen:root.perm;onPicked:key=>root.perm=key}
                    Input{id:byteField;visible:!Catalog.lengths[root.type];Layout.fillWidth:false;Layout.preferredWidth:54;validator:IntValidator{bottom:1;top:Catalog.byteLimit(root.type)} Accessible.name:"可变字节数"}
                }
                Label{visible:root.slotEditor;secondary:true;text:"默认地址（可在应用时填写）"}
                Input{id:address;objectName:"slotAddress";visible:root.slotEditor}
                RowLayout{visible:root.slotEditor&&!["Bool","String","Hex","StringFp"].includes(root.type);Label{text:"小数位"} WorkbenchSpinBox{id:decimals;theme:root.theme;objectName:"slotDecimals";from:0;to:6}}
                Input{id:description;visible:root.slotEditor;placeholderText:"说明（可选）"}
                Label{visible:!!root.error;color:root.theme.red;text:root.error;Layout.fillWidth:true;wrapMode:Text.Wrap}
            }
            RowLayout{Layout.alignment:Qt.AlignRight;ButtonItem{text:"取消";onClicked:editor.close()}ButtonItem{objectName:"saveTemplateEdit";text:"保存";primary:true;onClicked:root.accept()}}
        }
    }
}
