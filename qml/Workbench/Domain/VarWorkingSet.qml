import QtQuick
import Workbench.Models
import "BindingCatalog.js" as Bindings

QtObject {
    id: store
    property var rows: []
    property var devices: []
    property var layout: buildLayout([])
    property var errorKeys: new Set()
    readonly property var devicePositions: indexDevices(devices)
    property var mappedDeviceIds: []
    readonly property VariableTableModel tableModel: VariableTableModel { flushIntervalMs: 33 }
    readonly property int readingRevision: tableModel.readingRevision
    signal configurationChanged()
    function indexDevices(list) {
        const indexes=new Map()
        for(let i=0;i<list.length;i++) if (!indexes.has(String(list[i].id))) indexes.set(String(list[i].id),i)
        return indexes
    }
    function buildLayout(configured) {
        const byDevice=new Map(), orphans=new Map(), polling=new Map()
        const labels=new Map()
        function append(group,id,row) {
            if(!group.has(id))group.set(id,[])
            group.get(id).push(row)
        }
        for(const row of configured) {
            if(row.device===-2)append(orphans,row.deviceId||"",row)
            else append(byDevice,row.device,row)
            if(row.device>=0 && row.poll && row.access!=="WO" && row.kind!=="自由协议")append(polling,row.deviceId,row)
            labels.set(row.key,[String(row.name||"").toLowerCase(),String(row.address||"").toLowerCase()])
        }
        return {all:configured, positions:Bindings.rowIndexes(configured), byDevice:byDevice, orphans:orphans,
                polling:polling, labels:labels, searches:new Map()}
    }
    function replaceRows(next) {
        rows=next
        layout=buildLayout(next)
        errorKeys=new Set(next.filter(r=>r.error).map(r=>r.key))
        tableModel.resetRows(next)
    }
    function scopeRows(device,orphan) {
        if(device===-1)return layout.all
        return (device===-2 ? layout.orphans.get(orphan) : layout.byDevice.get(device)) || []
    }
    function filterRows(device,orphan,filter,term) {
        const source=scopeRows(device,orphan)
        const polling=filter==="polling"
        let selected=source
        if(term || polling) {
            const key=JSON.stringify([device,device===-2?orphan:"",polling,term])
            const cache=layout.searches
            if(!cache.has(key)) {
                const labels=layout.labels
                selected=source.filter(r=>{
                    if(polling && !r.poll)return false
                    const text=labels.get(r.key)
                    return !term || text[0].includes(term) || text[1].includes(term)
                })
                if(selected.length===source.length)selected=source
                if(cache.size>=16)cache.delete(cache.keys().next().value)
                cache.set(key,selected)
            } else selected=cache.get(key)
        }
        if(filter!=="error")return selected
        const errors=errorKeys
        return selected.filter(r=>errors.has(r.key))
    }
    readonly property var kinds: ["Bool","Int16","UInt16","Int32","UInt32","Int64","UInt64","Float","Double","String","Hex","StringFp","自由协议"]
    function configOf(row) {
        var cfg = {key:row.key,deviceId:row.deviceId || (devices[row.device] ? devices[row.device].id : ""),name:row.name,
            address:row.address,kind:row.kind,unit:row.unit,period:row.period,poll:!!row.poll,access:row.access,note:row.note||"",category:row.category||"",
            decimals:row.decimals || 0,templateName:row.templateName || "",templateId:row.templateId || "",slotId:row.slotId || "",byteLength:row.byteLength || 2,
            rxStart:row.rxStart || "",rxEnd:row.rxEnd || "",txStart:row.txStart || "",txEnd:row.txEnd || "",
            rxHex:!!row.rxHex,txHex:!!row.txHex,split:row.split!==false,payload:row.payload || ""}
        if(row.orphan && indexFor(cfg.deviceId)<0)cfg.orphan=true
        return cfg
    }
    function emptyReading() { return {value:"",age:"—",updated:"",observedAt:0,lastReadAt:0,lastReadValue:"",error:false,stale:false,awaitingRead:false} }
    function indexFor(id) {
        return id ? (devicePositions.get(String(id)) ?? -2) : -2
    }
    function load(configs) {
        var next=[], used=new Set(), rawDevices=new Set()
        for (const cfg of Array.from(configs || [])) {
            if (!cfg || !cfg.name || !kinds.includes(cfg.kind)) continue
            const key=String(cfg.key || cfg.id || "")
            if(!key || used.has(key)) continue
            const id=String(cfg.deviceId || (devices[cfg.device] ? devices[cfg.device].id : "") || "")
            if(indexFor(id)<0 && !cfg.orphan)continue
            if(cfg.kind==="自由协议" && rawDevices.has(id))continue
            used.add(key)
            if(cfg.kind==="自由协议")rawDevices.add(id)
            const defaults={address:"",name:"",unit:"",access:"RW",period:200,kind:"UInt16"}
            const config=configOf(Object.assign(defaults,cfg,{key:key,deviceId:id}))
            next.push(Object.assign(config,emptyReading(),{device:indexFor(id)}))
        }
        replaceRows(next)
    }
    function remapDevices(choices) {
        if(choices.length===mappedDeviceIds.length && choices.every((d,i)=>String(d.id)===mappedDeviceIds[i]))return
        mappedDeviceIds=choices.map(d=>String(d.id))
        var changed=false
        const positions=indexDevices(choices)
        const next=rows.map(function(row) {
            if(!row.deviceId)return row
            const index=positions.get(String(row.deviceId)) ?? -2
            if(index===row.device)return row
            changed=true
            return Object.assign({},row,{device:index})
        })
        if(changed)replaceRows(next)
    }
    function clock() { return Qt.formatTime(new Date(), "HH:mm:ss") }
    function hasRaw(device, exceptKey) { return rows.some(r => r.device === device && r.kind === "自由协议" && r.key !== exceptKey) }
    function lookup(key) {
        const position=layout.positions[key]
        const row=position>=0 ? rows[position] : null
        return row?.key===key ? row : null
    }
    // O(1) live reading update: mutates the row object in place and pushes to C++ VariableTableModel
    // for 33 ms coalesced dataChanged emission — zero full-array copying, zero delegate rebuilds.
    function update(key, changes) {
        const old=lookup(key)
        if(!old)return
        const hadError=!!old.error
        Object.assign(old,changes)
        tableModel.updateReading(key,changes)
        if(!!old.error!==hadError) {
            const errors=new Set(errorKeys)
            if(old.error)errors.add(key)
            else errors.delete(key)
            errorKeys=errors
        }
    }
    function markDeviceOffline(deviceId) {
        const deviceIdx=devicePositions.get(String(deviceId))
        const list=deviceIdx>=0 ? (layout.byDevice.get(deviceIdx) || []) : rows.filter(r=>r.deviceId===deviceId)
        for(const r of list) {
            r.stale=true
            r.awaitingRead=r.access!=="WO"
            r.age="离线"
        }
        tableModel.markDeviceOffline(String(deviceId),"离线")
        return list.map(r=>r.key)
    }
    function refreshAges(now, onlineList) {
        const onlineIds=onlineList.map(d=>String(d.id))
        const onlineSet=new Set(onlineIds)
        for(const r of rows) {
            if(!onlineSet.has(String(r.deviceId)))continue
            if(r.awaitingRead) {
                const waiting=r.kind==="自由协议"?"等待报文":"等待读取"
                if(r.age!==waiting || !r.stale){ r.age=waiting; r.stale=true; tableModel.updateReading(r.key,{age:waiting,stale:true}) }
                continue
            }
            if(!r.observedAt)continue
            const sec=Math.max(0,now-r.observedAt)/1000
            const age=r.access==="WO"?"—":sec<60?sec.toFixed(1)+"s":sec<3600?Math.floor(sec/60)+"m":Math.floor(sec/3600)+"h"
            const stale=r.access!=="WO" && sec>10
            if(r.age!==age || r.stale!==stale){ r.age=age; r.stale=stale; tableModel.updateReading(r.key,{age:age,stale:stale}) }
        }
    }
    function updateConfig(key, changes) {
        var old=lookup(key)
        if(!old || !Object.keys(changes).some(k=>old[k]!==changes[k]))return
        const affectsWire=["address","kind","byteLength","decimals","deviceId"]
        if(affectsWire.some(k=>k in changes && changes[k]!==old[k]))changes=Object.assign(emptyReading(),changes)
        if(changes.poll && !old.poll)changes=Object.assign({},changes,{awaitingRead:true,stale:true,age:"等待读取"})
        const next=rows.slice()
        next[layout.positions[key]]=Object.assign({},old,changes)
        replaceRows(next)
        configurationChanged()
    }
    function applyTemplateRows(device, template, edits, obsoleteKeys) {
        const remove=new Set(obsoleteKeys||[])
        const next=rows.filter(r=>r.device!==device || !remove.has(r.key)), deviceId=devices[device].id
        const positions=Bindings.rowIndexes(next)
        let added=0,updated=0
        for(const edit of edits) {
            const idx=edit.oldKey ? (positions[edit.oldKey] ?? -1) : -1
            const old=idx>=0?next[idx]:null
            const cfg={device:device,deviceId:deviceId,name:edit.name,kind:edit.kind,address:edit.address.trim(),byteLength:edit.byteLength,
                access:edit.access,note:edit.description||"",decimals:edit.decimals||0,templateName:template.name,templateId:template.id,slotId:edit.id}
            if(old) {
                if(cfg.access==="WO"){cfg.poll=false;cfg.period=0}
                else if(old.access==="WO" && !old.period)cfg.period=200
                if(Object.keys(cfg).every(k=>cfg[k]===old[k]))continue
                const resets=old.address!==cfg.address || old.kind!==cfg.kind || old.byteLength!==cfg.byteLength || (old.decimals||0)!==cfg.decimals || (cfg.access==="WO" && old.access!=="WO")
                next[idx]=Object.assign({},old,resets?emptyReading():{},cfg);updated++
            }else{
                next.push(Object.assign(emptyReading(),{unit:"",period:cfg.access==="WO"?0:200,poll:false},cfg,{key:newKey()}));added++
            }
        }
        if(added||updated||next.length!==rows.length){replaceRows(next);configurationChanged()}
        return {added:added,updated:updated}
    }
    function remove(key) {
        if(!lookup(key))return
        replaceRows(rows.filter(r=>r.key!==key))
        configurationChanged()
    }
    function detachTemplate(deviceId) {
        const next=rows.filter(r=>r.deviceId!==deviceId || !(r.templateId||r.templateName))
        const count=rows.length-next.length
        if(count){replaceRows(next);configurationChanged()}
        return count
    }
    function newKey() {
        var key
        do {
            key="var-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2)+"-"+Math.random().toString(36).slice(2)
        } while(lookup(key))
        return key
    }
    function save(device, fields) {
        var found = lookup(fields.key)
        fields=Object.assign({},fields,{deviceId:devices[device] ? String(devices[device].id || "") : (found ? found.deviceId || "" : fields.deviceId || "")})
        if (found) {
            var next = Object.assign({}, fields, { device:device })
            if (found.device !== device || found.kind !== fields.kind || found.address !== fields.address)
                Object.assign(next,{ value:"",updated:"",age:"—",error:false,stale:false })
            updateConfig(found.key,next)
            return found.key
        }
        var added=Object.assign(emptyReading(),{unit:"",period:200,poll:false,access:"RW"},fields,{device:device})
        added.key=fields.key || newKey()
        replaceRows(rows.concat([added]))
        configurationChanged()
        return added.key
    }
    function byteCount(kind) { return ({Bool:1, Int16:2, UInt16:2, Int32:4, UInt32:4, Float:4, Int64:8, UInt64:8, Double:8})[kind] || 0 }
    function formatInput(kind, input, decimals) {
        if(kind==="String" || kind==="StringFp") return {value:input}
        var val=input.trim()
        if(kind==="Bool"){
            if(["ON","TRUE","1"].indexOf(val.toUpperCase())>=0) return {value:"ON"}
            if(["OFF","FALSE","0"].indexOf(val.toUpperCase())>=0) return {value:"OFF"}
            return {error:"请输入 ON 或 OFF"}
        }
        if(kind==="Hex"){
            var hex=val.replace(/\s/g,"").toUpperCase()
            return /^(?:[0-9A-F]{2})+$/.test(hex) ? {value:hex} : {error:"请输入完整的 HEX 字节"}
        }
        if(kind==="Int64" || kind==="UInt64"){
            const m=/^([+-]?)(\d+)(?:\.(\d+))?$/.exec(val)
            const places=decimals || 0
            if(!m || (m[3] || "").length>places || kind==="UInt64" && m[1]==="-")return {error:"请输入符合范围及小数位设置的 "+kind}
            const scaled=(m[2]+(m[3]||"").padEnd(places,"0")).replace(/^0+(?=\d)/,"")
            const max=kind==="UInt64" ? "18446744073709551615" : m[1]==="-" ? "9223372036854775808" : "9223372036854775807"
            if(scaled.length>max.length || scaled.length===max.length && scaled>max)return {error:"数值超出 "+kind+" 范围"}
            return {value:val}
        }
        var n=Number(val)
        if(!val || !Number.isFinite(n)) return {error:"请输入有效数值"}
        var limits={Int16:[-32768,32767],UInt16:[0,65535],Int32:[-2147483648,2147483647],UInt32:[0,4294967295]}
        var range=limits[kind]
        if(range){
            var digits=val.match(/^[-+]?(\d+)(?:\.(\d+))?$/)
            if(!digits || (digits[2]||"").length>(decimals||0)) return {error:"请输入符合小数位设置的数值"}
            var scaled=Math.round(n*Math.pow(10,decimals||0))
            if(scaled<range[0] || scaled>range[1]) return {error:"数值超出 "+kind+" 范围"}
        }
        return {value:val}
    }
}
