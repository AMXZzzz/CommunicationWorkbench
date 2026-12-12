.pragma library

var labels = {all:"全部", offline:"未连接", connecting:"连接中", online:"在线", reconnecting:"重连中", error:"连接失败"}
var filters = ["all","offline","connecting","online","reconnecting","error"]
function code(device) {
    if (device.online) return "online"
    // Older example projects saved translated labels, including 已暂停 for a manual disconnect.
    for (const key of ["connecting","reconnecting","error"])
        if (device.state === key || device.state === labels[key]) return key
    return "offline"
}
function canConnect(device) {
    const state=code(device)
    return state==="offline" || state==="error"
}

// Connection state changes do not invalidate a configuration edit.
function configuration(device) {
    const copy=Object.assign({},device)
    delete copy.online
    delete copy.state
    delete copy.lastError
    return copy
}
function configKey(device) {
    if(!device)return ""
    const config=configuration(device)
    return JSON.stringify(Object.keys(config).sort().map(k=>[k,config[k]]))
}
