.pragma library

var kinds=["Bool","Int16","UInt16","Int32","UInt32","Float","Int64","UInt64","Double","String","StringFp","Hex"]
var lengths={Bool:1,Int16:2,UInt16:2,Int32:4,UInt32:4,Float:4,Int64:8,UInt64:8,Double:8}
var accessLabels={RO:"只读",RW:"可读写",WO:"只写"}
function availableKinds(current){return current==="StringFp"?kinds.concat([current]):kinds}
function validKind(kind){return kind==="StringFp" || kinds.includes(kind)}
function byteLimit(kind){return kind==="StringFp"?32767:250}
function uid(type){return type+"-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2)}
function idOf(t){return t.id||"legacy:"+encodeURIComponent(t.name)}
function access(value){return value==="RO"||value==="只读"?"RO":value==="WO"||value==="只写"?"WO":"RW"}
function normalize(records) {
    const generic=records.find(t=>t.name==="通用启停控制")
    return records.map(t=>{
        const id=idOf(t)
        const base=t.baseId!==undefined?t.baseId:t.includesBase?(generic?idOf(generic):"legacy:"+encodeURIComponent("通用启停控制")):""
        const includes=Array.from(t.includes || (base?[base]:[]))
        return {id:id,name:t.name,baseId:includes[0]||"",includes:includes,
            points:(t.points||[]).map(p=>[p[0],p[1],Number(p[2])||lengths[p[1]]||16,accessLabels[access(p[3])],p[4]||"",p[5]||"",p[6]||"legacy:"+encodeURIComponent(p[0]),p[7]||0])}
    })
}
function resolve(list,id,allowMissing){
    const first=list.find(t=>t.id===id)
    if(!first)return {slots:[],error:"请先选择模板"}
    const path=new Set(),memo=new Map(),byId=new Map(list.map(t=>[t.id,t]))
    function expand(key){
        if(path.has(key))throw Error("模板之间存在循环引用")
        if(memo.has(key))return memo.get(key)
        const t=byId.get(key)
        if(!t){if(allowMissing)return [];throw Error("继承的模板已缺失："+key)}
        path.add(key)
        const slots=new Map()
        for(const parent of t.includes || (t.baseId?[t.baseId]:[]))
            for(const s of expand(parent))slots.set(s.name.toLowerCase(),s)
        for(const p of t.points)slots.set(p[0].toLowerCase(),{
            ownerId:t.id,ownerName:t.name,id:JSON.stringify([t.id,p[6]]),localId:p[6],name:p[0],kind:p[1],
            byteLength:p[2],access:access(p[3]),description:p[4],address:p[5],decimals:p[7]||0})
        path.delete(key)
        const result=Array.from(slots.values());memo.set(key,result);return result
    }
    try{return {slots:expand(id),error:""}}catch(e){return {slots:[],error:e.message}}
}
function canInherit(list,id,baseId) {
    const stack=baseId?[baseId]:[],visited=new Set()
    while(stack.length){
        const key=stack.pop()
        if(key===id)return false
        if(visited.has(key))continue
        visited.add(key)
        const t=list.find(r=>r.id===key)
        if(!t)return false
        stack.push(...(t.includes || (t.baseId?[t.baseId]:[])))
    }
    return true
}
function removeTemplates(records,ids) {
    const removed=new Set(ids)
    const kept=normalize(records).filter(t=>!removed.has(t.id))
    for(const t of kept) {
        t.includes=t.includes.filter(id=>!removed.has(id))
        t.baseId=t.includes[0]||""
    }
    return kept
}
