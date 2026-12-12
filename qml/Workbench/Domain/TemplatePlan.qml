import QtQml
import "TemplateCatalog.js" as Catalog

QtObject {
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
        if(result.error){error=result.error;return}
        applied(idx,"模板已应用 · 新增 "+result.added+" 条，更新 "+result.updated+" 条，移除 "+removed+" 条")
    }
}
