// Shared by the Qt and browser device editors. The saved route still uses a single endpoint.
function defaultTcpPort(protocol) {
    if (protocol === "modbus-tcp") return "502"
    if (protocol === "siemens-s7-1200" || protocol === "siemens-s7-200smart") return "102"
    return protocol === "panasonic-mewtocol" ? "9094" : ""
}

function isRawProtocol(protocol) {
    return protocol === "raw-tcp" || protocol === "raw-serial"
}

function prefersSerial(protocol, endpoint) {
    return /^(COM\d+\b|\/dev\/)/i.test(endpoint)
        || (protocol === "modbus-rtu" || protocol === "modbus-ascii") && !endpoint.includes(":")
}

function splitTcpEndpoint(value) {
    const text = String(value || "").trim()
    const bracketed = /^\[([^\]]*:[^\]]*)\](?::([^:]*))?$/.exec(text)
    if (bracketed) return {host: bracketed[1], port: bracketed[2] || ""}
    const pair = /^([^:]+):([^:]*)$/.exec(text)
    return pair ? {host: pair[1], port: pair[2]} : {host: text, port: ""}
}

function validTcpPort(value) {
    return /^\d+$/.test(value) && Number(value) >= 1 && Number(value) <= 65535
}

function tcpFields(protocol, hostText, portText) {
    const parts = splitTcpEndpoint(hostText)
    const host = parts.host, port = parts.port || String(portText ?? "").trim() || defaultTcpPort(protocol)
    if (!host) return {field: "host", error: "请输入设备 IP 或主机名。"}
    const invalidHost = {field: "host", error: "请输入有效的设备 IP 或主机名。"}
    if (/[\s\/\\@?#\[\]]/.test(host)) return invalidHost
    // Scope IDs belong outside the IPv6 literal used for validation, and are escaped in a URI.
    const ipv6 = host.includes(":")
    const zone = ipv6 ? /^(.+?)%(?:25)?([\w.~-]+)$/.exec(host) : null
    const literal = zone ? zone[1] : host
    if (literal.includes("%") || (/^\d+(\.\d+){3}$/.test(literal) && literal.split(".").some(n => Number(n) > 255))) return invalidHost
    try {
        const url = new URL("http://" + (ipv6 ? "[" + literal + "]" : literal))
        if (!url.hostname) return invalidHost
    } catch (error) { return invalidHost }
    if (!validTcpPort(port)) return {field: "port", error: "请输入设备监听的 TCP 端口（1–65535）。"}
    const address = ipv6 ? "[" + literal + (zone ? "%25" + zone[2] : "") + "]" : host
    return {host: host, port: String(Number(port)), endpoint: address + ":" + Number(port), error: ""}
}

function tcpHint(protocol, host) {
    if (/^(localhost\.?|127(?:\.\d+){3}|::1)$/i.test(splitTcpEndpoint(host).host))
        return "此地址连接本机。连接现场设备时，请填写设备 IP。"
    return protocol === "raw-tcp" ? "本软件作为 TCP 客户端连接设备的监听端口。" : ""
}

