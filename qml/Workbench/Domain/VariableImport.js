.pragma library
.import "WebExchange.js" as Exchange

function planImport(store,devices,source,operation,target){
    try{
        const data=JSON.parse(source)
        const items=Array.isArray(data)?Exchange.fields(data).map(v=>v.dataType?Exchange.variable(Object.assign({},v,{id:v.id||store.newKey()})):v):data.variables
        if(!Array.isArray(items)||!items.length)throw Error("文件中没有变量配置")
        if(!["all","route","merge","append"].includes(operation) || (operation==="route"&&!target))throw Error("请选择导入范围")
        const base=store.rows.filter(r=>operation!=="all" && (operation!=="route" || r.deviceId!==target))
        const next=base.slice(), seen=new Set(base.map(r=>r.key)), imported=new Set()
        let added=0,skipped=0
        for(const item of items){
            if(!item||!store.kinds.includes(item.kind)||typeof item.name!=="string"||!item.name.trim())throw Error("变量名称或类型无效")
            const owner=String(item.deviceId||devices[item.device]?.id||"")
            if(!owner)throw Error(item.name+" · 缺少所属设备")
            if(operation==="route" && owner!==target){skipped++;continue}
            const device=store.indexFor(owner)
            const raw=item.kind==="自由协议", writableOnly=item.access==="WO"
            if(raw && (item.templateId||item.templateName))throw Error("自由协议变量不能来自模板")
            if(!raw && !item.templateId && (!item.address || typeof item.address!=="string"))throw Error(item.name+" · 缺少地址")
            for(const field of ["rxStart","rxEnd","txStart","txEnd"]){
                const mark=String(item[field]||"")
                if(raw && !/^text:/i.test(mark) && !/^(?:[\da-f]{2})*$/i.test(mark.replace(/\s/g,"")))throw Error(item.name+" · 分隔符格式无效")
            }
            let key=String(item.key||item.id||"")
            if(!key || (seen.has(key) && operation!=="merge") || imported.has(key))key=store.newKey()
            if(!raw && !["RW","RO","WO"].includes(item.access||"RW"))throw Error(item.name+" · 读写方向无效")
            if(!raw && !writableOnly && item.period!=null && (!Number.isInteger(Number(item.period))||Number(item.period)<1))throw Error(item.name+" · 轮询周期无效")
            if(["String","Hex","StringFp"].includes(item.kind) && item.byteLength!==undefined &&
                (!Number.isInteger(item.byteLength)||item.byteLength<1 || (item.kind==="StringFp" && item.byteLength>32767)))throw Error(item.name+" · 长度无效")
            const row=Object.assign({},store.configOf(Object.assign({},item,{key:key,device:device,deviceId:owner,orphan:device===-2})),store.emptyReading(),
                {key:key,device:device,name:item.name.trim(),address:raw?"":item.address,kind:item.kind,access:raw?"RAW":item.access||"RW",
                period:raw||writableOnly?0:Math.max(1,Number(item.period)||200),poll:!raw&&!writableOnly&&!!item.poll,decimals:Exchange.precision(item.decimals)})
            const pos=operation==="merge" && seen.has(key)?next.findIndex(r=>r.key===key):-1
            if(pos>=0)next[pos]=row;else next.push(row)
            seen.add(key);imported.add(key);added++
        }
        if(!added)throw Error("文件中没有所选设备的变量，已保留原点表")
        const rawOwners=new Set()
        for(const row of next)if(row.kind==="自由协议"){
            if(rawOwners.has(row.deviceId))throw Error(row.deviceId+" · 每台设备只允许一个自由协议变量")
            rawOwners.add(row.deviceId)
        }
        return {rows:next,added:added,removed:store.rows.length-base.length,skipped:skipped}
    }catch(e){return {error:e.message}}
}
