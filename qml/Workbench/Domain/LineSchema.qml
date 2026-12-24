import QtQml
import Workbench.Models
import "BindingCatalog.js" as Bindings
import "MonitorValues.js" as Values

QtObject {
    property var devices: []
    property var variableRows: []
    function clone(v) { return JSON.parse(JSON.stringify(v)) }
    function importStateMap(map,defaults){
        const values=["run","stop","alarm"].map((k,i)=>String(map[k]??defaults[i]))
        if(map.manual!==undefined || map.aging!==undefined)values.push(String(map.manual??""),String(map.aging??""))
        return values
    }
    function uid(group) { return group+"-"+Date.now().toString(36)+"-"+Math.random().toString(36).slice(2,10) }
    function options(choices) { return choices.map(item=>({key:item[0],label:item[1]})) }
    readonly property var catalog: Bindings.create(devices, variableRows)
    function variable(key) { return Bindings.rowFor(catalog,key) }
    function deviceName(id) { return catalog.byDevice[id]?.name || (id ? "设备引用已失效" : "") }
    function deviceOptions() { return Bindings.deviceChoices(devices) }
    function availableDevices(line,currentId,group,recordId) {
        const used=new Set()
        for(const key of ["stations","solos"])for(const row of line?.[key] || [])
            if(key!==group || row.id!==recordId)used.add(row.deviceId)
        return devices.filter(d=>d.id===currentId || !used.has(d.id))
    }
    function stationName(st) {return st?.followDeviceName ? (catalog.byDevice[st.deviceId]?.name || st.name) : st?.name}
    function variableOwner(key) { return Bindings.deviceOf(variable(key), devices) }
    readonly property var stationRoles: ["state","start","stop","reset"]
    function bindingStates(st) {
        return stationRoles.map(role=>{
            const key=st?.bindings?.[role]
            if(!key)return "optional"
            return Bindings.point(catalog,key,st.deviceId,role==="state"?"read":"write")?"bound":"invalid"
        })
    }
    function variableOptions(deviceId,access) { return Bindings.choices(catalog,deviceId,access,false) }
    function kpiOptions() { return Bindings.choices(catalog,"","read",true) }
    function command() {return {value:"1",mode:"pulse",pulseMs:300}}
    function rule() {return {id:uid("rule"),name:"新报警",code:"",severity:"alarm",variableKey:"",op:"==",threshold:"1",advice:""}}
    function parameter() {return {id:uid("param"),name:"新参数",unit:"",precision:0,variableKey:""}}
    function metric(name) {return {id:uid("kpi"),name:name,source:"variable",variableKey:"",deviceId:"",constant:"",unit:""}}
    function station(name,id) {
        return {id:id||uid("station"),name:name,deviceId:"",bindings:{state:"",start:"",stop:"",reset:""},commands:{start:command(),stop:command(),reset:command()},
                useLineMapping:true,mapping:["1","0","2"],valueKey:"",relatedKeys:[],paramBindings:{},rules:[]}
    }
    function line(name,id) {
        return {id:id||uid("line"),name:name,masterDeviceId:"",stateKey:"",mapping:["1","0","2"],params:[],rules:[],solos:[],stations:[],
                kpis:[]}
    }
    function requireArray(v,label) {if(!Array.isArray(v)) throw Error(label+"格式错误");return v}
    function checkId(id,label,used) {
        if (id===null || id===undefined || id==="") return
        if (typeof id!=="string" || used.has(id)) throw Error(label+" ID 无效或重复")
        used.add(id)
    }
    function stableId(current,fallback,reserved,assigned) {
        if (current && !assigned.has(current)) {assigned.add(current);return current}
        let candidate=fallback
        while (reserved.has(candidate) || assigned.has(candidate)) candidate+="-"
        assigned.add(candidate)
        return candidate
    }
    function validateList(arr) {
        requireArray(arr,"产线列表")
        const ids=new Set()
        for(const l of arr) {
            if(!l || typeof l.name!=="string" || !l.name.trim())throw Error("产线名称为空")
            checkId(l.id,"产线",ids)
            const points=new Set()
            for(const s of requireArray(l.stations,"工站列表")) {
                if(!s || typeof s.name!=="string" || !s.name.trim())throw Error("工站名称为空")
                checkId(s.id,"工站",points)
            }
            for(const key of ["rules","params","kpis"])if(l[key]!==undefined)requireArray(l[key],key)
        }
    }
    function migrateLines(items, projectDevices, projectVariables) {
        validateList(items)
        const incoming = Bindings.create(projectDevices, projectVariables)
        const reserved = new Set(items.map(item=>item.id).filter(Boolean)), assigned = new Set()
        return items.map((raw,index)=>{
            const id=stableId(raw.id,"legacy-line-"+index,reserved,assigned)
            return normalize(Object.assign({},raw,{id:id}),index,incoming)
        })
    }
    function deviceRef(raw, field, route, label, data) {
        if (raw[field] !== undefined) return raw[field] || ""
        if (raw[route] !== undefined) return raw[route] || ""
        return label ? Bindings.legacyDevice(data || catalog, label) : ""
    }
    function pointRef(raw, deviceId, access, data, acrossDevices) {
        if (raw.variableKey !== undefined) return raw.variableKey || ""
        if (raw.variableId !== undefined) return raw.variableId || ""
        return Bindings.legacyPoint(data || catalog, raw.variableName || raw.variable || "", deviceId, access, acrossDevices)
    }
    function rulesFor(records, owner, prefix, data) {
        return (records || []).map((r,i)=>{
            let op=typeof r.op==="number"?(Values.operators[r.op] || "invalid"):r.op,operand=r.threshold??r.operand
            if(!op && typeof r.condition==="string"){
                const bit=/^bit\s*(\d+)\s*(?:=\s*([01]))?$/i.exec(r.condition.trim())
                const comparison=/^(==|!=|<=|>=|<|>)\s*(.+)$/.exec(r.condition.trim())
                if(bit){op=bit[2]==="0"?"bitClear":"bitSet";operand=bit[1]}
                else if(comparison){op=comparison[1];operand=comparison[2]}
            }
            return Object.assign({id:prefix+"-rule-"+i,name:r.title||"报警",severity:r.qtSeverity|| (r.critical===false?"warning":"alarm"),code:"",advice:""},r,
                {op:op||(r.variableId!==undefined?"bitSet":"=="),threshold:String(operand??(r.variableId!==undefined?"0":"1")),variableKey:pointRef(r,owner,"read",data,false)})
        })
    }
    function normalizeStation(raw,lineId,index,data) {
        const st=Object.assign(station(raw.name,raw.id || lineId+"-s"+index),raw)
        st.deviceId=deviceRef(raw,"deviceId","routeId",raw.device,data)
        if(raw.followDeviceName===undefined && raw.routeId && typeof raw.state==="object")st.followDeviceName=true
        const legacyBindings=raw.deviceId===undefined && (raw.routeId!==undefined || raw.device!==undefined)
        const bindings={},commands={}
        for (const role of stationRoles) {
            const ref=raw.bindings?.[role] ?? raw[role]
            const access=role==="state"?"read":"write"
            // Current bindings contain stable keys, including keys whose variable has since been removed.
            if (ref && typeof ref==="object") bindings[role]=pointRef(ref,st.deviceId,access,data,false)
            else if (!ref) bindings[role]=""
            else if (!legacyBindings && raw.bindings?.[role]!==undefined) bindings[role]=ref
            else bindings[role]=Bindings.legacyPoint(data || catalog,ref,st.deviceId,access,false)
            if (role!=="state") {
                const config=command()
                // Old Qt records with no explicit pulse wrote once. WebPointRef defaults to 300 ms.
                if(!(ref && typeof ref==="object" && "variableId" in ref))config.mode="hold"
                if (ref && typeof ref==="object" && ref.writeValue!==undefined) config.value=String(ref.writeValue)
                const pulse=ref?.pulseMs ?? (legacyBindings ? raw.bindings?.pulseMs : undefined)
                if (pulse!==undefined) {
                    config.mode=Number(pulse)>0?"pulse":"hold"
                    config.pulseMs=Math.max(1,Number(pulse)||300)
                }
                commands[role]=Object.assign(config,raw.commands?.[role] || {})
            }
        }
        st.bindings=bindings;st.commands=commands
        if (!raw.paramBindings && Array.isArray(raw.params)) {
            for(const binding of raw.params) if(binding.paramId)st.paramBindings[binding.paramId]=binding.variableId || ""
        }
        if (!raw.mapping && raw.stateMap) {
            st.useLineMapping=false
            st.mapping=importStateMap(raw.stateMap,st.mapping)
        }
        if (raw.valueKey===undefined && raw.valueVariable) st.valueKey=Bindings.legacyPoint(data || catalog,raw.valueVariable,st.deviceId,"read",false)
        if (raw.relatedKeys===undefined && Array.isArray(raw.related)) st.relatedKeys=raw.related.map(v=>Bindings.legacyPoint(data || catalog,typeof v==="string"?v:v?.name,st.deviceId,"read",false))
        st.relatedKeys=(st.relatedKeys || []).filter(Boolean)
        st.rules=rulesFor(raw.rules || raw.alarms,st.deviceId,st.id,data)
        return st
    }
    function normalize(raw,index,data) {
        const l=Object.assign(line(raw.name,raw.id || "legacy-line-"+index),raw)
        l.id=raw.id || "legacy-line-"+index
        l.masterDeviceId=deviceRef(raw,"masterDeviceId","controllerRouteId",raw.master,data)
        if(raw.stateKey===undefined && raw.state)l.stateKey=pointRef(raw.state,l.masterDeviceId,"read",data,false)
        if (!raw.mapping && raw.stateMap) l.mapping=importStateMap(raw.stateMap,l.mapping)
        l.params=(raw.params || []).map((p,i)=>{
            if (Array.isArray(p)) p={name:p[0],unit:p[1],precision:Number(p[2])||0,variable:p[3]}
            return Object.assign({id:l.id+"-param-"+i,precision:p.decimals || 0},p,{variableKey:pointRef(p,l.masterDeviceId,"write",data,false)})
        })
        l.rules=rulesFor(raw.rules || raw.alarms,l.masterDeviceId,l.id,data)
        const stations=raw.stations || [], stationIds=new Set(stations.map(s=>s.id).filter(Boolean)), stationAssigned=new Set()
        l.stations=stations.map((s,i)=>{
            const id=stableId(s.id,l.id+"-s"+i,stationIds,stationAssigned)
            return normalizeStation(Object.assign({},s,{id:id}),l.id,i,data)
        })
        l.kpis=(raw.kpis || []).map(k=>{
            const key=pointRef(k,k.deviceId || "","read",data,!k.deviceId)
            let owner=k.deviceId
            if (owner===undefined) {
                const source=data || catalog
                owner=Bindings.deviceOf(Bindings.rowFor(source,key),source.devices)
            }
            return Object.assign({},k,{variableKey:key,deviceId:owner || ""})
        })
        const solos=raw.solos || raw.solo || [], usedIds=new Set(solos.map(s=>s.id).filter(Boolean)), assigned=new Set()
        l.solos=solos.map((s,i)=>{
            const id=stableId(s.id,l.id+"-solo-"+i,usedIds,assigned)
            const owner=deviceRef(s,"deviceId","routeId",s.device || s.name,data)
            const metrics=s.metrics || (s.fieldVariableIds || []).map(key=>({variableKey:key}))
            const solo=Object.assign({},s,{id:id,deviceId:owner,metrics:metrics.map(m=>Object.assign({},m,{variableKey:pointRef(m,owner,"read",data,false)}))})
            return solo
        })
        return l
    }
}
