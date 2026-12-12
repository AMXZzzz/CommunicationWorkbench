pragma ComponentBehavior: Bound
import QtQuick
import Workbench.Primitives
import Workbench.Domain
import QtQuick.Controls
import QtQuick.Layouts
import "../Domain/TemplateCatalog.js" as Catalog

WorkbenchPopup {
    id:dialog
    required property var store
    required property var devices
    required property var records
    property string templateId:""
    property string deviceId:""
    property var edits:[]
    property string error:""
    property string revision:""
    readonly property var obsoleteKeys: {
        if(!chosenDevice || !template || !templateId)return []
        const keys=new Set(edits.map(e=>e.oldKey).filter(Boolean))
        const names=new Set(edits.map(e=>e.name.toLowerCase()))
        return store.rows.filter(r=>r.deviceId===deviceId && (r.templateId || r.templateName) &&
            !keys.has(r.key) && !names.has(r.name.toLowerCase())).map(r=>r.key)
    }
    readonly property var library:Catalog.normalize(records)
    readonly property var template:library.find(t=>t.id===templateId)
    readonly property var chosenDevice:devices.find(d=>d.id===deviceId)
    readonly property int pickedCount:edits.filter(e=>e.include).length
    signal applied(int index,string message)
    parent:Overlay.overlay;anchors.centerIn:parent;modal:true;focus:true;closePolicy:Popup.CloseOnEscape
    padding:16;width:Math.min(925,parent?parent.width-30:925)
    height:Math.min(parent?parent.height-35:590,Math.max(275,210+Math.min(8,edits.length)*43+(error?24:0)))
    background:Rectangle{color:dialog.theme.surface;radius:8;border.color:dialog.theme.borderStrong}
    scrimColor: "#7804080e"
    function showFor(id,index){
        templateId=id && library.some(t=>t.id===id)?id:library.length===1?library[0].id:""
        deviceId=devices[index]?.id||""
        rebuild();open()
    }
    function match(slot,scope){
        const exact=scope.filter(r=>r.slotId===slot.id)
        if(exact.length)return exact
        const named=scope.filter(r=>r.kind!=="自由协议" && r.name.toLowerCase()===slot.name.toLowerCase())
        const claimed=named.filter(r=>r.templateId===templateId || r.templateName===template?.name || r.templateName===slot.ownerName ||
                (templateId==="demo-tpl-fr" && r.templateName==="三菱变频器"))
        if(claimed.length)return claimed
        return named
    }
    function signature(row){return row?JSON.stringify([row.key,row.name,row.address,row.kind,row.byteLength||2,row.access,row.templateId||"",row.slotId||""]):""}
    function rebuild(){
        const def=Catalog.resolve(library,templateId)
        error=templateId&&def.error?def.error:"";edits=[]
        revision=JSON.stringify([template?.name,def])
        if(!chosenDevice||def.error)return
        const deviceIndex=devices.findIndex(d=>d.id===deviceId)
        const scope=store.rows.filter(r=>(r.deviceId||devices[r.device]?.id)===deviceId && r.device===deviceIndex)
        edits=def.slots.map(s=>{
            const hits=match(s,scope), old=hits.length===1?hits[0]:null
            return Object.assign({},s,{include:hits.length<=1,conflict:hits.length>1,oldKey:old?.key||"",original:signature(old),
                address:old?old.address:s.address,status:hits.length>1?"同名冲突":old?(old.slotId?"同步":"关联已有"):"新增"})
        })
    }
    function change(index,field,value){
        const next=edits.slice();next[index]=Object.assign({},next[index],{[field]:value})
        if(field==="kind")next[index].byteLength=Catalog.lengths[value]||next[index].byteLength||16
        edits=next;error=""
    }
    function confirm(){
        const idx=devices.findIndex(d=>d.id===deviceId), def=Catalog.resolve(library,templateId)
        if(idx<0||!template||def.error){error=def.error||"请选择模板和设备";return}
        if(revision!==JSON.stringify([template.name,def])){rebuild();error="模板已修改，请重新检查预览";return}
        const selected=edits.filter(e=>e.include)
        if(!selected.length && !obsoleteKeys.length){error="请勾选需要应用的功能槽";return}
        const scope=store.rows.filter(r=>(r.deviceId||devices[r.device]?.id)===deviceId)
        for(const e of selected){
            if(!Catalog.validKind(e.kind)||!Catalog.accessLabels[e.access]||!Number.isInteger(Number(e.byteLength))||Number(e.byteLength)<1||Number(e.byteLength)>Catalog.byteLimit(e.kind)){error="请检查「"+e.name+"」的数据类型、长度和权限";return}
            const hits=match(e,scope), old=hits.length===1?hits[0]:null
            if(hits.length>1 || signature(old)!==e.original){rebuild();error="设备变量已变化，请重新检查预览";return}
        }
        const removed=obsoleteKeys.length
        const result=store.applyTemplateRows(idx,template,selected,obsoleteKeys)
        close();applied(idx,"模板已应用 · 新增 "+result.added+" 条，更新 "+result.updated+" 条，移除 "+removed+" 条")
    }
    component Label:Text{font.family:dialog.theme.font;font.pixelSize:12;color:dialog.theme.muted;verticalAlignment:Text.AlignVCenter;elide:Text.ElideRight}
    component Pick:LineChoice{theme:dialog.theme}
    component Act:VarAction{theme:dialog.theme}
    contentItem:ColumnLayout{
        spacing:10
        RowLayout{Layout.fillWidth:true;Label{Layout.fillWidth:true;text:"应用寄存器模板";font.pixelSize:17;font.weight:Font.DemiBold;color:dialog.theme.ink}Act{text:"关闭";plain:true;onClicked:dialog.close()}}
        RowLayout{
            Layout.fillWidth:true;spacing:7
            Label{text:"模板"}Pick{objectName:"applyTemplatePick";Layout.fillWidth:true;placeholder:"选择模板";chosen:dialog.templateId;options:dialog.library.map(t=>({key:t.id,label:t.name}));onPicked:key=>{dialog.templateId=key;dialog.rebuild()}}
            Label{text:"目标设备"}Pick{objectName:"applyDevicePick";Layout.fillWidth:true;placeholder:"选择设备";chosen:dialog.deviceId;options:dialog.devices.map(d=>({key:d.id,label:d.name+" · "+d.endpoint}));onPicked:key=>{dialog.deviceId=key;dialog.rebuild()}}
        }
        Rectangle{Layout.fillWidth:true;implicitHeight:32;color:dialog.theme.elevated;radius:4
            RowLayout{anchors.fill:parent;anchors.leftMargin:8;anchors.rightMargin:8;spacing:5
                Item{Layout.preferredWidth:26}Label{Layout.fillWidth:true;Layout.preferredWidth:115;text:"功能名称"}
                Label{Layout.fillWidth:true;Layout.preferredWidth:165;text:"设备地址"}Label{Layout.preferredWidth:95;text:"类型"}
                Label{Layout.preferredWidth:46;text:"字节"}Label{Layout.preferredWidth:81;text:"权限"}Label{Layout.preferredWidth:55;text:"操作"}
            }
        }
        ListView{
            id:grid;objectName:"templatePreviewGrid";Layout.fillWidth:true;Layout.fillHeight:true;clip:true;model:dialog.edits.length;ScrollBar.vertical:ScrollBar{}
            delegate:Item{
                id:row;required property int index;readonly property var e:dialog.edits[index]||{}
                width:grid.width;height:43
                Rectangle{width:parent.width;height:1;anchors.bottom:parent.bottom;color:dialog.theme.line}
                RowLayout{
                    anchors.fill:parent;anchors.leftMargin:8;anchors.rightMargin:8;spacing:5
                    WorkbenchCheckBox{theme:dialog.theme
                        id:included;Layout.preferredWidth:26;checked:!!row.e.include;enabled:!row.e.conflict
                        Accessible.name:"应用"+(row.e.name||"");onClicked:dialog.change(row.index,"include",checked)
                        indicator:Rectangle{
                            anchors.centerIn:parent;width:16;height:16;radius:3;color:included.checked?dialog.theme.accent:dialog.theme.recessed
                            border.color:included.activeFocus?dialog.theme.accentInk:included.checked?dialog.theme.accent:dialog.theme.borderStrong
                            Text{anchors.centerIn:parent;text:included.checked?"✓":"";color:dialog.theme.accentText;font.pixelSize:12}
                        }
                    }
                    Label{Layout.fillWidth:true;Layout.preferredWidth:115;text:row.e.name||"";color:dialog.theme.ink}
                    VarInput{objectName:"applyAddress"+row.index;theme:dialog.theme;Layout.fillWidth:true;Layout.preferredWidth:165;enabled:!!row.e.include;placeholderText:"填写地址";text:row.e.address||"";onTextEdited:dialog.change(row.index,"address",text)}
                    Pick{Layout.preferredWidth:95;enabled:!!row.e.include;optional:false;options:Catalog.availableKinds(row.e.kind).map(k=>({key:k,label:k}));chosen:row.e.kind||"";onPicked:key=>dialog.change(row.index,"kind",key)}
                    VarInput{theme:dialog.theme;Layout.preferredWidth:46;enabled:!!row.e.include&&!Catalog.lengths[row.e.kind];text:String(row.e.byteLength||"");validator:IntValidator{bottom:1;top:Catalog.byteLimit(row.e.kind)} onTextEdited:dialog.change(row.index,"byteLength",Number(text))}
                    Pick{Layout.preferredWidth:81;enabled:!!row.e.include;optional:false;options:["RO","RW","WO"].map(k=>({key:k,label:Catalog.accessLabels[k]}));chosen:row.e.access||"";onPicked:key=>dialog.change(row.index,"access",key)}
                    Label{Layout.preferredWidth:55;text:row.e.status||"";color:row.e.conflict?dialog.theme.amber:row.e.oldKey?dialog.theme.muted:dialog.theme.okInk}
                }
            }
            Label{anchors.centerIn:parent;visible:!grid.count;text:!dialog.library.length?"当前工程没有寄存器模板":!dialog.devices.length?"请先在设备管理中添加设备":!dialog.templateId||!dialog.deviceId?"选择模板和目标设备以预览变量":"此模板没有可应用的功能槽"}
        }
        Label{visible:!!dialog.error;color:dialog.theme.red;Layout.fillWidth:true;text:dialog.error;wrapMode:Text.Wrap}
        RowLayout{
            Layout.fillWidth:true;Label{Layout.fillWidth:true;text:dialog.obsoleteKeys.length?"将移除当前模板中已不存在的 "+dialog.obsoleteKeys.length+" 条设备模板变量":"地址可稍后填写。新增变量默认关闭轮询。"}
            Act{text:"取消";onClicked:dialog.close()}
            Act{objectName:"confirmTemplateApply";primary:true;enabled:!!dialog.chosenDevice && !!dialog.template && !dialog.error && (dialog.pickedCount>0 || dialog.obsoleteKeys.length>0);text:"确认应用（"+dialog.pickedCount+"）";onClicked:dialog.confirm()}
        }
    }
}
