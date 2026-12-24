.pragma library

// Physical identity excludes names, online state and display preferences.
function routeSignature(d) {
    const route=[d.id,d.protocol,d.transport,d.endpoint,d.station,d.order,d.rack,d.slot,
        d.host,d.port,d.addressMode,d.baudRate,d.dataBits,d.parity,d.stopBits]
    if(d.bitWriteMode==="rmw")route.push("rmw")
    return JSON.stringify(route)
}
function signalSignature(d,r) {
    return !d || !r ? "" : JSON.stringify([routeSignature(d),r.key,r.address,r.kind,r.byteLength||2,r.decimals||0,r.access])
}
function freshnessMs(row) {
    return row.poll ? Math.max(10000,3*(row.period||200)) : 10000
}

function deviceOf(row, devices) {
    if (row?.deviceId) return row.deviceId
    return Number.isInteger(row?.device) && row.device >= 0 ? devices[row.device]?.id || "" : ""
}

function rowIndexes(rows) {
    const positions = Object.create(null)
    for (let i = 0; i < rows.length; ++i) {
        const key = rows[i].key
        if (key) positions[key] = positions[key] === undefined ? i : -1
    }
    return positions
}

function create(devices, rows, positions) {
    const byDevice = Object.create(null)
    for (const d of devices) if (d.id) byDevice[d.id] = d
    return {devices: devices, rows: rows, byDevice: byDevice, positions: positions || rowIndexes(rows), choices: new Map()}
}

function rowFor(data, key) {
    const index = data.positions[key]
    const row = index >= 0 ? data.rows[index] : null
    return row?.key === key ? row : null
}

function permits(row, access) {
    const mode = row.access || "RW"
    return row.kind !== "自由协议" && (access === "write" ? mode === "RW" || mode === "WO" : mode === "RW" || mode === "RO")
}

function distinguish(options) {
    const seen = Object.create(null)
    for (const o of options) seen[o.label] = (seen[o.label] || 0) + 1
    return options.map(o => seen[o.label] > 1 ? {key:o.key,label:o.label+" · "+o.key} : o)
}

function deviceChoices(devices) {
    return distinguish(devices.map(d=>{
        const parts=[d.name,d.protocol,d.endpoint]
        if ((d.protocol?.startsWith("modbus-") || d.protocol==="panasonic-mewtocol") &&
                d.station!=null && d.station!=="" && d.station!=="—") parts.push("站 "+d.station)
        return {key:d.id,label:parts.filter(Boolean).join(" · ")}
    }))
}

function point(data, key, deviceId, access) {
    const row = rowFor(data,key)
    return deviceId && data.byDevice[deviceId] && row && deviceOf(row, data.devices) === deviceId && permits(row, access) ? row : null
}

function choices(data, deviceId, access, acrossDevices) {
    const scope = JSON.stringify([deviceId,access,acrossDevices])
    if (data.choices.has(scope)) return data.choices.get(scope)
    const result = []
    for (const row of data.rows) {
        const owner = deviceOf(row, data.devices)
        if ((!acrossDevices && owner !== deviceId) || !point(data, row.key, owner, access)) continue
        const name = (acrossDevices ? data.byDevice[owner].name + " · " : "") + row.name
        const details = [row.address, row.kind].filter(Boolean).join(" · ")
        result.push({key: row.key, label: name + (details ? " (" + details + ")" : "")})
    }
    const options = distinguish(result)
    data.choices.set(scope, options)
    return options
}

// Name-based imports may resolve only once, against the incoming project's own catalog.
function legacyDevice(data, label) {
    if (typeof label !== "string" || !label.trim()) return ""
    const value = label.trim()
    const pieces = value.split(/\s+·\s+/)
    const matches = data.devices.filter(d => {
        if (d.id === value || d.name === value) return true
        const shortName = d.name.split(/\s+/)[0]
        const nameMatches = pieces[0] === d.name || (pieces[0] === shortName && pieces.slice(1).includes(d.endpoint))
        return nameMatches && pieces.slice(1).every(detail => detail === d.protocol || detail === d.endpoint)
    })
    return matches.length === 1 ? matches[0].id : ""
}

function legacyPoint(data, ref, deviceId, access, acrossDevices) {
    if (typeof ref !== "string" || !ref.trim()) return ""
    const value = ref.trim()
    const matches = data.rows.filter(row => {
        const owner = deviceOf(row, data.devices)
        return data.byDevice[owner] && (acrossDevices || owner === deviceId) &&
               (row.key === value || row.name === value || row.address === value)
    })
    const row = matches.length === 1 ? matches[0] : null
    return row && point(data, row.key, deviceOf(row, data.devices), access) ? row.key : ""
}
