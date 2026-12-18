import QtQuick

// A document key survives folder and file renames. Source text stays separate from tree metadata.
QtObject {
    id: book
    property var nodes: []
    property var sources: ({})
    property var dirty: []
    property var expanded: ["p0"]
    property string active: ""
    property int serial: 0
    readonly property ListModel tabs: ListModel {}
    readonly property var file: find(active)
    readonly property int project: file?.project ?? 0
    readonly property var rows: visibleRows()
    signal activated(string key)
    signal changed()

    function find(key) { return nodes.find(n=>n.key===key) }
    function children(key) { return nodes.filter(n=>n.parentKey===key) }
    function path(key) {
        const names=[]
        for (let n=find(key); n; n=find(n.parentKey)) names.unshift(n.name)
        return names.join(" / ")
    }
    function visibleRows() {
        const result=[]
        function visit(parent,depth) {
            for (const node of children(parent)) {
                result.push({node,depth})
                if (node.folder && expanded.includes(node.key)) visit(node.key,depth+1)
            }
        }
        visit("",0)
        return result
    }
    function toggle(key) {
        expanded = expanded.includes(key) ? expanded.filter(k=>k!==key) : expanded.concat([key])
    }
    function reveal(key) {
        const next=expanded.slice()
        for (let n=find(key); n; n=find(n.parentKey)) {
            if (n.folder && !next.includes(n.key)) next.push(n.key)
        }
        if (next.length!==expanded.length) expanded=next
    }
    function tabIndex(key) {
        for (let i=0;i<tabs.count;++i) if (tabs.get(i).fileKey===key) return i
        return -1
    }
    function open(key) {
        const node=find(key)
        if (!node || node.folder) return
        reveal(key)
        if (tabIndex(key)<0) tabs.append({fileKey:key})
        active=key
        activated(key)
    }
    function close(key) {
        const i=tabIndex(key)
        if (i<0) return
        tabs.remove(i)
        if (active===key) {
            if (tabs.count) open(tabs.get(Math.min(i,tabs.count-1)).fileKey)
            else active=""
        }
    }
    function mark(key) {
        if (!dirty.includes(key)) dirty=dirty.concat([key])
        changed()
    }
    function edit(key,text) {
        if (sources[key]===text || !find(key)) return
        sources[key]=text
        mark(key)
    }
    function appendProject(project,index,source) {
        const parent="p"+index, key="entry"+index
        sources[key]=source
        nodes=nodes.concat([
            {key:parent, parentKey:"", project:index, folder:true, name:project.name},
            {key, parentKey:parent, project:index, folder:false, name:project.id+".cs"}
        ])
        return key
    }
    function normalized(name,folder) {
        name=name.trim()
        return folder ? name : name.replace(/\.cs$/i,"")+".cs"
    }
    function valid(parent,name,folder,except) {
        const base=folder ? name : name.slice(0,-3)
        return find(parent)?.folder && !!base && base.length<=80 && !/[\\\/:*?"<>|\x00-\x1f]/.test(base)
            && !/[. ]$/.test(base) && !children(parent).some(n=>n.key!==except && n.name.toLowerCase()===name.toLowerCase())
    }
    function create(parent,name,folder,source) {
        name=normalized(name,folder)
        if (!valid(parent,name,folder,"")) return ""
        const key="item"+(++serial)
        const project=find(parent).project
        if (!folder) {
            const id=name.slice(0,-3).replace(/[^a-zA-Z0-9_\u4e00-\u9fff]/g,"_").replace(/^[0-9]/,"_$&")
            sources[key]=source ?? "namespace Workshop;\n\npublic class "+id+"\n{\n    \n}\n"
        }
        nodes=nodes.concat([{key,parentKey:parent,project,folder,name}])
        if (folder) reveal(key)
        else open(key)
        mark(key)
        return key
    }
    function rename(key,name) {
        const n=find(key)
        if (!n?.parentKey) return false
        name=normalized(name,n.folder)
        if (!valid(n.parentKey,name,n.folder,key)) return false
        nodes=nodes.map(item=>item.key===key ? Object.assign({},item,{name}) : item)
        mark(key)
        return true
    }
    function remove(key) {
        if (!find(key)?.parentKey) return
        // Parents are always inserted before children.
        const removed=new Set([key])
        for (const n of nodes) if (removed.has(n.parentKey)) removed.add(n.key)
        for (const k of removed) {
            close(k)
            delete sources[k]
        }
        nodes=nodes.filter(n=>!removed.has(n.key))
        dirty=dirty.filter(k=>!removed.has(k))
        expanded=expanded.filter(k=>!removed.has(k))
        changed()
    }
    function snapshot() {
        const opened=[]
        for(let i=0;i<tabs.count;i++) opened.push(tabs.get(i).fileKey)
        return {nodes,sources,serial,expanded,active,opened}
    }
    function restore(state,projectCount) {
        const seen=new Map()
        if (!Array.isArray(state.nodes) || !state.sources || !Number.isInteger(state.serial)) return false
        for (const n of state.nodes) {
            if (!n.key || seen.has(n.key) || n.project<0 || n.project>=projectCount) return false
            if (n.parentKey) {
                const parent=seen.get(n.parentKey)
                if (!parent?.folder || parent.project!==n.project) return false
            } else if (!n.folder || n.key!=="p"+n.project) return false
            if (!n.folder && typeof state.sources[n.key]!=="string") return false
            seen.set(n.key,n)
        }
        for (let i=0;i<projectCount;i++) if (!seen.has("p"+i)) return false
        sources=state.sources
        serial=state.serial
        nodes=state.nodes
        expanded=state.expanded
        for (const key of state.opened) if (seen.has(key) && !seen.get(key).folder && tabIndex(key)<0) tabs.append({fileKey:key})
        if (tabIndex(state.active)>=0) open(state.active)
        else if (tabs.count) open(tabs.get(0).fileKey)
        return true
    }
}
