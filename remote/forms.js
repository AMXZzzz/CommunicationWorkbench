"use strict";

// Old projects can carry a default 2 even for fixed-width types.
const fixedBytes = {Bool:1, Int16:2, UInt16:2, Int32:4, UInt32:4, Float:4, Int64:8, UInt64:8, Double:8};
function variableBytes(point) {
  const kind=point.kind || "Int16";
  if(Object.hasOwn(fixedBytes,kind))return fixedBytes[kind];
  return point.byteLength || ({String:16,Hex:16,StringFp:32})[kind] || 0;
}

function protocolProfile(id) { return state?.protocolOptions?.[id] || {}; }
function isRawProtocol(id) { return !!protocolProfile(id).raw; }
function deviceStation(d) {
  const profile=protocolProfile(d.protocol);
  return !profile.raw && !profile.direct && d.station && d.station!=="—" ? " · 站 "+d.station : "";
}

function dialog(title, fields, apply, accept = "保存") {
  D.querySelector("h2").textContent = title;
  D.querySelector(".error").textContent = "";
  const box = D.querySelector(".fields");
  box.replaceChildren(...fields);
  el("accept").textContent = accept;
  el("accept").hidden = !apply;
  el("cancel").textContent = apply ? "取消" : "关闭";
  el("dialogForm").onsubmit = async (e) => {
    e.preventDefault();
    if (!apply) { D.close();return; }
    el("accept").disabled = true;
    try {
      await apply();
      D.close();
      await refresh();
    } catch (err) {
      D.querySelector(".error").textContent = err.message;
    } finally {
      el("accept").disabled = false;
    }
  };
  D.showModal();
}
function confirmAction(title, text, kind, args) {
  const rev = state.revision;
  dialog(
    title,
    [node("p", text)],
    () => act(kind, { ...args, confirmed: true }, rev),
    "确认",
  );
}

function field(label, value, options) {
  const l = node("label", label),
    input = node(options ? "select" : "input");
  if (options)
    for (const o of options) {
      const op = node("option", Array.isArray(o) ? o[1] : o);
      op.value = Array.isArray(o) ? o[0] : o;
      input.append(op);
    }
  input.value = value ?? "";
  l.append(input);
  return [l, input];
}
function table(headers, rows) {
  const shell = node("div", null, "table"),
    t = node("table"),
    tr = node("tr");
  headers.forEach((h) => tr.append(node("th", h)));
  t.append(tr);
  for (const row of rows) {
    const r = node("tr");
    for (const v of row) {
      const cell = node("td");
      if (v instanceof Node) cell.append(v);
      else cell.textContent = v ?? "—";
      r.append(cell);
    }
    t.append(r);
  }
  if (!rows.length) {
    const r = node("tr"),
      cell = node("td", "暂无记录", "muted");
    cell.colSpan = headers.length;
    r.append(cell);
    t.append(r);
  }
  shell.append(t);
  return shell;
}

function sectionEdit(section, records = state.config[section]) {
  const box = node("textarea", null, "json");
  box.setAttribute("aria-label", "配置 JSON");
  box.value = JSON.stringify(records, null, 2);
  const rev = state.revision;
  dialog(tabs[section] + " · 配置 JSON", [box], () =>
    act("configure", { section, records: JSON.parse(box.value) }, rev),
  );
}
function download(name, obj) {
  const a = node("a"),
    u = URL.createObjectURL(
      new Blob([typeof obj === "string" ? obj : JSON.stringify(obj, null, 2)], {
        type: "text/plain;charset=utf-8",
      }),
    );
  a.href = u;
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(u), 1000);
}
function importSection(section) {
  const variableRoute=variablesView.route;
  const f = node("input");
  f.type = "file";
  f.accept = ".json";
  f.onchange = async () => {
    try {
      const text=await f.files[0].text();
      if(section==="lines"){
        const revision=state.revision,preview=await api("action",{kind:"parseLinePack",text,revision});
        dialog("导入产线",[node("p","合并 "+preview.count+" 条产线，同 ID 的产线将更新。")],()=>configureRows("lines",preview.records,revision),"确认导入");
        return;
      }
      if(section==="templates"){
        const revision=state.revision;
        const preview=await api("action",{kind:"parseTemplatePack",text,revision});
        const summary=[node("p","合并 "+preview.count+" 套模板，共 "+preview.records.length+" 套。")];
        for(const [id,issue] of Object.entries(preview.issues))summary.push(node("p",(preview.records.find(t=>t.id===id)?.name||id)+" · "+issue+"。修复引用后可应用到设备。","bad"));
        dialog("导入模板",summary,()=>configureRows(section,preview.records,revision),"确认导入");
        return;
      }
      const revision=state.revision;
      if(section==="devices" || section==="variables"){
        const modes=[["append","追加变量"],...(variableRoute?[["route","覆盖所选设备"]]:[]),["all","覆盖全部变量"],["merge","按 ID 更新"]];
        const [label,select]=field("导入方式",variableRoute?"route":"append",modes), summary=node("p");
        let plan=null,sequence=0;
        const preview=async()=>{
          const token=++sequence;plan=null;
          try{
            const result=await api("action",{kind:"parseConfigPack",section,text,revision,mode:select.value,route:variableRoute});
            if(token!==sequence)return;
            plan=result;summary.textContent="将导入 "+result.added+" 条"+(section==="variables"?"，覆盖删除 "+result.removed+" 条，跳过 "+result.skipped+" 条。":"。");
          }catch(e){if(token===sequence)summary.textContent=e.message}
        };
        select.onchange=preview;
        dialog("导入"+tabs[section],section==="variables"?[label,summary]:[summary],()=>{
          if(!plan)throw Error("请核对导入文件及范围");return configureRows(section,plan.records,revision)
        },"确认导入");
        await preview();return;
      }
      const parsed=JSON.parse(text);
      sectionEdit(section,Array.isArray(parsed)?parsed:parsed[section]);
    } catch (e) {
      say(e.message);
    }
  };
  f.click();
}

function recordForm(section, record) {
  const variableRoute=variablesView.route;
  const rev = state.revision,
    next = structuredClone(record || {}),
    dev = section === "devices",
    fields = [],
    inputs = {};
  function add(k, t, v, opt) {
    const [l, i] = field(t, v, opt);
    fields.push(l);
    inputs[k] = i;
  }
  let deviceEndpoint;
  add("name", "名称", next.name);
  if (dev) {
    add("protocol", "协议", next.protocol || "modbus-tcp", state.protocols);
    const originalEndpoint = String(next.endpoint || "");
    const serialAtOpen = next.transport ? next.transport === "serial" : prefersSerial(protocolProfile(next.protocol),originalEndpoint);
    const savedAddress = splitTcpEndpoint(serialAtOpen ? "" : originalEndpoint,protocolProfile(next.protocol));
    const [hostLabel, host] = field("设备 IP / 主机名", savedAddress.host+savedAddress.path);
    const [tcpPortLabel, tcpPort] = field("TCP 端口", savedAddress.port);
    const hint = node("p", "", "muted");
    host.name = "tcpHost";
    tcpPort.name = "tcpPort";
    host.placeholder = "例如 192.168.1.50 或 scanner.local";
    tcpPort.inputMode = "numeric";
    hint.setAttribute("aria-live", "polite");
    fields.push(hostLabel, tcpPortLabel, hint);
    add("station", "站号", next.station || "1");
    add("order", "字节序", next.order || protocolProfile(next.protocol).order || "ABCD", [
      "ABCD",
      "BADC",
      "CDAB",
      "DCBA",
    ]);
    add("transport", "传输", next.transport || "", [
      ["", "协议默认"],
      ["tcp", "TCP"],
      ["serial", "串口"],
    ]);
    add("timeoutMs", "通讯超时 ms", next.timeoutMs ?? 2000);
    add("minIoIntervalMs", "最小 I/O 间隔 ms", next.minIoIntervalMs);
    add("readGapRegisters","轮询合并（仅限已确认可读的间隔）",String(next.readGapRegisters||0),[["0","仅连续地址"],["1","可跨 1 个寄存器"],["2","可跨 2 个寄存器"]]);
    add("bitWriteMode", "寄存器位写入", next.bitWriteMode || "fc22", [
      ["fc22", "FC22 掩码写（默认）"],
      ["rmw", "FC03 + FC06 读改写"],
    ]);
    const bitWarning=node("p","写前两次读值不同会取消。读写分两步，请勿与其他上位机同时写同一命令字。","muted");
    fields.push(bitWarning);
    add("autoConnect", "启动后连接", next.autoConnect === false ? "0" : "1", [
      ["1", "是"],
      ["0", "否"],
    ]);
    add("rack", "S7 机架", next.rack ?? 0);
    add("slot", "S7 槽位", next.slot ?? protocolProfile(inputs.protocol.value).slot ?? 0);
    const parsed=serialAtOpen ? /^([^\s·,]+)(?:\s*[·, ]\s*(\d+)\s+([5-8])([NEOMS])(1\.5|1|2))?$/i.exec(originalEndpoint) : null;
    const [portLabel,port]=field("串口",parsed&&!parsed[1].includes(":")?parsed[1]:""), list=node("datalist");list.id="serial-ports";
    port.setAttribute("list",list.id);portLabel.append(list);fields.push(portLabel);
    const formParts=[portLabel], framing={};
    for(const [key,title,value,opts] of [["baud","波特率",parsed?.[2]||"9600"],["bits","数据位",parsed?.[3]||String(protocolProfile(inputs.protocol.value).bits||8),["5","6","7","8"]],["parity","校验位",parsed?.[4]||"N",["N","E","O","M","S"]],["stop","停止位",parsed?.[5]||"1",["1","1.5","2"]]]){
      const [l,i]=field(title,value,opts);fields.push(l);formParts.push(l);framing[key]=i
    }
    let modes;
    function serialMode(){
      if(modes.length===1)return modes[0]==="serial";
      return inputs.transport.value ? inputs.transport.value==="serial" : prefersSerial(protocolProfile(inputs.protocol.value),originalEndpoint);
    }
    function showMedia(){
      const protocol=inputs.protocol.value, serial=serialMode(), address=tcpFields(protocolProfile(protocol),host.value,tcpPort.value);
      const defaultPort=defaultTcpPort(protocolProfile(protocol));
      tcpPort.placeholder=defaultPort ? defaultPort+"（协议默认）" : "设备监听端口，1–65535";
      hostLabel.hidden=tcpPortLabel.hidden=host.disabled=tcpPort.disabled=serial;
      host.setCustomValidity(!serial && address.field==="host" ? address.error : "");
      tcpPort.setCustomValidity(!serial && address.field==="port" ? address.error : "");
      hint.textContent=address.error && (host.value || tcpPort.value || originalEndpoint)
        ? address.error : tcpHint(protocolProfile(protocol),host.value);
      hint.hidden=serial || !hint.textContent;
      inputs.transport.parentNode.hidden=modes.length===1;
      const profile=protocolProfile(protocol);
      hostLabel.firstChild.textContent=profile.opcUa?"主机及路径":"设备 IP / 主机名";
      host.placeholder=profile.opcUa?"例如 192.168.1.50/UA/Line":"例如 192.168.1.50 或 scanner.local";
      inputs.station.parentNode.hidden=!!(profile.raw||profile.direct);
      inputs.order.parentNode.hidden=!!(profile.raw||profile.opcUa);
      const modbus=["modbus-tcp","modbus-rtu","modbus-ascii"].includes(protocol);
      inputs.readGapRegisters.parentNode.hidden=!modbus;
      inputs.bitWriteMode.parentNode.hidden=!modbus;
      bitWarning.hidden=!modbus || inputs.bitWriteMode.value!=="rmw";
      for(const part of formParts)part.hidden=!serial;
      inputs.rack.parentNode.hidden=inputs.slot.parentNode.hidden=!(protocolProfile(protocol).slot>=0);
    }
    host.oninput=tcpPort.oninput=showMedia;
    inputs.bitWriteMode.onchange=showMedia;
    host.onchange=()=>{
      const parts=splitTcpEndpoint(host.value,protocolProfile(inputs.protocol.value));
      if(parts.port && !tcpFields(protocolProfile(inputs.protocol.value),host.value,tcpPort.value).error){
        host.value=parts.host+parts.path;tcpPort.value=parts.port;
      }
      showMedia();
    };
    let job=0;
    async function chooseProtocol(changed){
      const token=++job,protocol=inputs.protocol.value;
      const profile=protocolProfile(protocol);
      modes=profile.modes||["tcp"];
      if(changed){
        inputs.transport.value="";inputs.order.value=profile.order||"ABCD";
        inputs.bitWriteMode.value="fc22";
        if(profile.slot>=0){inputs.rack.value="0";inputs.slot.value=String(profile.slot)}
        if(modes.includes("serial"))framing.bits.value=String(profile.bits||8);
      }
      showMedia();
      try{
        const result=await api("action",{kind:"deviceFormOptions",protocol,revision:rev});
        if(job!==token)return;
        list.replaceChildren(...(result.ports||[]).map(v=>{const opt=node("option");opt.value=v;return opt}));
        if(result.modes?.length)modes=result.modes;
        for(const opt of inputs.transport.options)opt.disabled=opt.value && !modes.includes(opt.value);
        if(changed && result.order)inputs.order.value=result.order;showMedia();
      }catch(e){say(e.message)}
    }
    deviceEndpoint=()=>{
      if(!serialMode()){
        const address=tcpFields(protocolProfile(inputs.protocol.value),host.value,tcpPort.value);
        if(address.error)throw Error(address.error);
        return address.endpoint;
      }
      if(!port.value.trim()||!/^[1-9]\d*$/.test(framing.baud.value))throw Error("请填写串口及有效波特率");
      const profile=protocolProfile(inputs.protocol.value);
      if(profile.fixedBits && Number(framing.bits.value)!==profile.bits)throw Error(inputs.protocol.value+" 需要 "+profile.bits+" 个数据位");
      return port.value.trim()+" · "+framing.baud.value+" "+framing.bits.value+framing.parity.value+framing.stop.value
    };
    inputs.protocol.onchange=()=>chooseProtocol(true);inputs.transport.onchange=showMedia;chooseProtocol(false);
  } else {
    add(
      "deviceId",
      "所属设备",
      next.deviceId || (state.config.devices.some(d=>d.id===variableRoute)?variableRoute:state.config.devices[0]?.id),
      state.config.devices.map((d) => [
        d.id,
        d.name + " · " + d.endpoint + deviceStation(d),
      ]),
    );
    add("kind", "类型", next.kind || "Int16", [
      "Bool",
      "Int16",
      "UInt16",
      "Int32",
      "UInt32",
      "Int64",
      "UInt64",
      "Float",
      "Double",
      "String",
      "Hex",
      ...(next.kind==="StringFp"?["StringFp"]:[]),
      ...(!next.templateId?["自由协议"]:[]),
    ]);
    add("address", "地址", next.address);
    add("access", "权限", next.access || "RW", ["RW", "RO", "WO", "RAW"]);
    add("unit", "单位", next.unit);
    add("note", "备注", next.note);
    add("decimals", "小数位", next.decimals || 0);
    add("byteLength", "字节数", variableBytes(next));
    add("period", "轮询周期 ms", next.period || 200);
    add("poll", "轮询", next.poll ? "1" : "0", [
      ["0", "关闭"],
      ["1", "开启"],
    ]);
    for (const k of [
      ["rxStart", "接收起始符"],
      ["rxEnd", "接收结束符"],
      ["txStart", "发送起始符"],
      ["txEnd", "发送结束符"],
    ])
      add(k[0], k[1], next[k[0]]);
    if (next.templateId) {
      for (const key of ["access","note"]) inputs[key].disabled=true;
    }
    const hint=node("p",null,"muted");fields.push(hint);let stamp=0;
    const explain=async()=>{
      const token=++stamp,who=state.config.devices.find(d=>d.id===inputs.deviceId.value);
      if(!who||inputs.kind.value==="自由协议"){hint.textContent="";return}
      try{const ans=await api("action",{kind:"inspectAddress",protocol:who.protocol,address:inputs.address.value,revision:rev});
        if(token===stamp)hint.textContent=ans.text||""}catch(e){if(token===stamp)hint.textContent=e.message}
    };
    const syncFields=()=>{
      const protocol=state.config.devices.find(d=>d.id===inputs.deviceId.value)?.protocol;
      const direct=!!protocolProfile(protocol).direct;
      inputs.address.placeholder=({"mitsubishi-mc":"D100 或 M0","omron-fins":"D100 或 D100.02","opc-ua":"ns=2;s=Temperature 或 ns=2;i=1001"})[protocol]||"";
      for(const opt of inputs.kind.options){
        if(["自由协议","StringFp"].includes(opt.value))opt.hidden=opt.disabled=direct;
      }
      if(direct && ["自由协议","StringFp"].includes(inputs.kind.value))inputs.kind.value="";
      const rawMode=inputs.access.querySelector('option[value="RAW"]');
      rawMode.hidden=rawMode.disabled=direct;
      if(direct && inputs.access.value==="RAW")inputs.access.value="RW";
      const raw=inputs.kind.value==="自由协议";
      for(const k of ["rxStart","rxEnd","txStart","txEnd"])inputs[k].parentNode.hidden=!raw;
      for(const k of ["address","access","unit","period","decimals","byteLength","poll"])inputs[k].parentNode.hidden=raw;
      inputs.byteLength.disabled=Object.hasOwn(fixedBytes,inputs.kind.value);
      inputs.poll.disabled=inputs.access.value==="WO";explain()
    };
    inputs.kind.onchange=()=>{inputs.byteLength.value=variableBytes({kind:inputs.kind.value});inputs.decimals.value=0;syncFields()};
    inputs.access.onchange=syncFields;inputs.address.oninput=explain;inputs.deviceId.onchange=syncFields;syncFields();
  }
  dialog(
    (record ? "编辑" : "添加") + (dev ? "设备" : "变量"),
    fields,
    async () => {
      for (const [k, i] of Object.entries(inputs)) next[k] = i.value.trim();
      if (!next.name) throw Error("请填写名称");
      if (dev) {
        next.endpoint=deviceEndpoint();
        if(Number(next.readGapRegisters)>0 && ["modbus-tcp","modbus-rtu","modbus-ascii"].includes(next.protocol))next.readGapRegisters=Number(next.readGapRegisters);
        else delete next.readGapRegisters;
        if(next.bitWriteMode!=="rmw" || !["modbus-tcp","modbus-rtu","modbus-ascii"].includes(next.protocol))
          delete next.bitWriteMode;
        if(isRawProtocol(next.protocol)){next.station=record?.station ?? "—";next.order=record?.order || "ABCD"}
        if(protocolProfile(next.protocol).direct)next.station="1";
        if(protocolProfile(next.protocol).opcUa)next.order="ABCD";
        const bounded = (key, lo, hi) => {
          const n = Number(next[key]);
          if (!Number.isInteger(n) || n < lo || n > hi)
            throw Error("请检查 " + key + " 的有效范围 " + lo + "–" + hi);
          next[key] = n;
        };
        bounded("timeoutMs", 100, 60000);
        if (next.minIoIntervalMs) bounded("minIoIntervalMs", 0, 2147483647);
        else delete next.minIoIntervalMs;
        if (protocolProfile(next.protocol).slot>=0) {
          bounded("rack", 0, 7);
          bounded("slot", 0, 31);
        } else {
          delete next.rack;
          delete next.slot;
        }
        next.autoConnect = next.autoConnect === "1";
      } else {
        for (const k of ["period", "byteLength", "decimals"]) {
          next[k] = Number(next[k]);
          if (!Number.isInteger(next[k]) || next[k] < 0)
            throw Error("数值设置无效");
        }
        next.poll = next.poll === "1";
        const protocol = state.config.devices.find(d=>d.id===next.deviceId)?.protocol;
        if(!next.kind || (protocolProfile(protocol).direct && ["自由协议","StringFp"].includes(next.kind)))throw Error("请为当前设备选择支持的数据类型");
        if (next.kind!=="自由协议" && protocol?.startsWith("modbus-") && next.address.includes(".")) {
          const hint = await api("action",{kind:"inspectAddress",protocol,address:next.address,revision:rev});
          if (hint.invalid) throw Error(hint.text);
          if (hint.registerBit !== undefined && next.kind!=="Bool") throw Error("保持寄存器位地址需要 Bool 类型");
        }
        if (next.kind === "自由协议") {
          next.access = "RAW";next.address="";next.period=0;next.poll = false;
        }else if(next.access==="WO"){
          next.period=0;next.poll=false;
        }
        if (next.decimals > 6) throw Error("小数位应为 0 至 6");
      }
      const key = dev ? "id" : "key";
      if (!record)
        next[key] =
          (dev ? "dev-" : "var-") +
          Date.now().toString(36) +
          "-" +
          Array.from(crypto.getRandomValues(new Uint32Array(2))).join("-");
      const rows = record
        ? state.config[section].map((v) => (v[key] === record[key] ? next : v))
        : state.config[section].concat(next);
      await act("configure", { section, records: rows }, rev);
    },
  );
}

function editVariable(v) {
  recordForm("variables", v);
}
function controls() {
  return [
    configButton("导入 JSON", () => importSection(page)),
    configButton("导出 JSON", async() => download(page + ".json", page==="templates"?(await api("action",{kind:"templatePack",revision:state.revision})).pack:state.config[page])),
    configButton("编辑 JSON", () => sectionEdit(page)),
    ...(["devices","variables"].includes(page)?[configButton("导出 Web 格式",async()=>download(page==="devices"?"web-devices.json":"web-variables.json",(await api("action",{kind:"configPack",section:page,revision:state.revision})).pack))]:[]),
    ...(page==="lines"?[configButton("导出 Web JSON",async()=>download("web-lines.json",(await api("action",{kind:"linePack",revision:state.revision})).pack))]:[]),
  ];
}
function moreActions(...items) {
  const trigger=button("更多操作",()=>{
    const menu=node("div",null,"action-list");
    const rev=state.revision;
    menu.append(...items);
    // Close this sheet before the chosen action opens a confirmation or an editor.
    menu.addEventListener("click",event=>{
      if(!event.target.closest("button"))return;
      D.close();
      if(rev!==state.revision){
        event.stopPropagation();
        say("工程已更改，请重新选择操作");
      }
    },true);
    dialog(tabs[page]+" · 更多操作",[menu],null);
  });
  trigger.setAttribute("aria-haspopup","dialog");
  return trigger;
}
