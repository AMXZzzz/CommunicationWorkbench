"use strict";
const el = (id) => document.getElementById(id);
const tabs = {
  mes: "MES 监控",
  lines: "产线配置",
  devices: "设备管理",
  variables: "变量配置",
  templates: "寄存器模板",
  log: "通讯日志",
  settings: "系统设置",
};
let page = Object.hasOwn(tabs, location.hash.slice(1))
    ? location.hash.slice(1)
    : "mes",
  state,
  csrf = "",
  search = "",
  pendingRefresh = null,
  serial = 0;
let incomingTemplate = new URLSearchParams(location.search).get("template");
let variableRoute="", variableView="", deviceStatus="", logLevel="", logCategory="", frozenLog=null, frozenAt=0;
let inspectedPoint=null, selectedVariable="";
const mesParamDrafts = new Map(), mesParamSends = new Map();
// Old projects can carry a default 2 even for fixed-width types.
const fixedBytes = {Bool:1, Int16:2, UInt16:2, Int32:4, UInt32:4, Float:4, Int64:8, UInt64:8, Double:8};
function variableBytes(point) {
  const kind=point.kind || "Int16";
  if(Object.hasOwn(fixedBytes,kind))return fixedBytes[kind];
  return point.byteLength || ({String:16,Hex:16,StringFp:32})[kind] || 0;
}
const D = el("dialog"),
  panel = el("panel");
const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
let pageArrival = null;
reducedMotion.addEventListener("change", () => {
  if (reducedMotion.matches) pageArrival?.cancel();
});
function node(tag, s, cls) {
  const n = document.createElement(tag);
  if (s != null) n.textContent = s;
  if (cls) n.className = cls;
  return n;
}
function button(s, fn) {
  const b = node("button", s);
  if (/^(删除|清空日志|移除)/.test(s)) b.className="danger";
  b.type = "button";
  b.onclick = () =>
    Promise.resolve()
      .then(fn)
      .catch((e) => say(e.message));
  return b;
}
function actions(...items) {
  const a = node("div", null, "actions");
  a.append(...items);
  return a;
}
let noticeTicket=0;
function say(s,ticket=0) {
  noticeTicket=ticket;
  const notice=el("notice");
  notice.replaceChildren();
  if(s){
    const close=button("×",()=>say(""));
    close.setAttribute("aria-label","关闭提示");
    notice.append(node("span",s),close);
  }
  if(el("alarms").open&&!D.open){const feedback=el("alarms").querySelector(".drawer-message");if(feedback)feedback.textContent=s||""}
}
async function copyLogText(text){
  if(!text){say("当前筛选没有日志");return}
  try{
    if(navigator.clipboard?.writeText){await navigator.clipboard.writeText(text);say("已复制筛选结果");return}
  }catch{}
  const draft=node("textarea");draft.value=text;
  document.body.append(draft);draft.select();
  const copied=document.execCommand("copy");draft.remove();
  if(copied){say("已复制筛选结果");return}
  draft.readOnly=true;dialog("复制筛选结果",[draft],()=>{},"完成");draft.select();
}
let localSession=false, lastEtag="", netLost=false;
let identity={};
function useSession(info){
  localSession=!!info.localSession;
  csrf=info.csrf;
  identity=info;
  el("logout").textContent=info.actor ? (info.canOperate ? info.actor+" · "+info.role : "只读巡检")+" · 退出" : "退出登录";
  el("logout").title=info.actor ? info.actor+" · "+info.role+" · 退出登录" : "退出登录";
}
const canOperate=()=>identity.canOperate!==false;
const canConfigure=()=>identity.canConfigure!==false;
// A button's required capability is independent of its caption and locale.
// The HTTP service checks the session again for every command.
function permissionButton(permission,label,fn,cls) {
  const allowed=permission==="configure"?canConfigure:canOperate;
  const b=button(label,()=>{if(allowed())return fn()});
  b.dataset.permission=permission;
  if(cls!==undefined)b.className=cls;
  if(!allowed()){
    b.disabled=true;
    b.title=permission==="configure"?"需要工程师权限":"请登录具有操作权限的个人账号";
  }
  return b;
}
const configButton=(...args)=>permissionButton("configure",...args);
const operateButton=(...args)=>permissionButton("operate",...args);
const configPrimary=(label,fn,cls="primary")=>configButton(label,fn,cls);
function reflectPermissions(){
  for(const b of document.querySelectorAll("[data-permission]")){
    if(b.dataset.permission==="configure"?!canConfigure():!canOperate())b.disabled=true;
  }
  if(!canOperate())for(const input of panel.querySelectorAll(".line-param-input,.write-cell input"))input.disabled=true;
}
const mobileTabKeys = [["mes","监控"],["variables","变量"],["devices","设备"],["log","日志"],["settings","设置"]];
if (/Huawei|HarmonyOS|Mobile|Android|iPhone/i.test(navigator.userAgent)) {
  document.documentElement.classList.add("is-phone");
}
function setDisconnected(lost, reason) {
  netLost = lost;
  if(state)updateConnection();
  const banner = el("reconnectBanner");
  if (!banner) return;
  banner.hidden = !lost;
  if (lost && reason) el("reconnectText").textContent = "连接已中断（" + reason + "），正在自动重连…";
}
function auth(show) {
  el("login").hidden = show;
  el("navToggle").hidden=!show;
  el("fullscreen").hidden=!show||!document.fullscreenEnabled;
  el("host").hidden=!show;
  el("app").hidden = !show;
  el("logout").hidden = !show||localSession;
  if (el("mobileTabs")) el("mobileTabs").hidden = !show;
  if (!show) {
    variableTooltip.hide();
    el("trendDialog")?.close();
    updateMesOutcome(null);
    liveFeed.stop();
    csrf = "";
    lastEtag = "";
    setDisconnected(false);
    localSession=false;
    identity={};
    state = null;
    frozenLog=null;logLevel="";logCategory="";logFollow=true;variableRoute="";variableView="";deviceStatus="";search="";inspectedPoint=null;
    showNav(false);
    el("alarms").close();
    writes.clear();
    selectedVariable="";
    frozenMes=null;soloVisibility.clear();allSolosOpen=true;
    mesParamDrafts.clear();mesParamSends.clear();
    el("mode").textContent = "";document.title="通讯调试工具";
    if (D.open) D.close();
    panel.replaceChildren();el("pageHead").replaceChildren();
    variableCells.clear();
    mesCells.length=0;
    flowObserver.disconnect();
    el("password").focus();
  }
}
function protocolProfile(id) { return state?.protocolOptions?.[id] || {}; }
function isRawProtocol(id) { return !!protocolProfile(id).raw; }

async function api(path, body, resume=true, etag="") {
  const opts = { credentials: "same-origin", cache: "no-store", headers: {} };
  if(path==="state" && page==="variables" && selectedVariable)
    opts.headers["X-Workbench-Point"]=encodeURIComponent(selectedVariable);
  if(path==="session")opts.headers["X-Workbench-Client"]="session";
  if(!body && etag) opts.headers["If-None-Match"] = etag;
  if(path==="state" && etag && state?.cursor){
    opts.headers["X-Workbench-Cursor"]=state.cursor;
    opts.headers["X-Workbench-Deltas"]="1";
  }
  if (body) {
    opts.method = "POST";
    opts.headers["Content-Type"] = "application/json";
    opts.headers["X-Workbench-CSRF"] = csrf;
    opts.body = JSON.stringify(body);
  }
  const res = await fetch("api/" + path, opts);
  if (res.status === 304) return { notModified: true, etag: res.headers.get("ETag") || etag };
  const reply = await res.json();
  if (!res.ok) {
    if(res.status===401 && resume && csrf && (path.startsWith("state") || localSession)){
      const current=await api("session",undefined,false);
      useSession(current);lastEtag="";
      // Never replay a device command after renewing a local session.
      if(body)throw Error("本机会话已更新，请核对后重新操作");
      return api(path,body,false);
    }
    if (res.status === 401) auth(false);
    throw Error(reply.error || "请求失败");
  }
  const nextTag = res.headers.get("ETag");
  if (!body && nextTag) reply.__etag = nextTag;
  return reply;
}
function linkValue(value,decimals=0,suffix=""){
  return Number.isFinite(value) && value>=0 ? value.toFixed(decimals)+suffix : "—";
}
function renderTrafficDetail(body){
  const id=body.dataset.linkDetail,device=state.config.devices.find(d=>d.id===id);
  const link=state.diagnostics?.[id], live=state.devices.find(d=>d.id===id);
  body.replaceChildren();
  if(!device){body.append(node("p","设备已移除"));return}
  if(link?.pulseWarning)body.append(node("p",link.pulseWarning,"alarm"));
  if(!live?.online && live?.error)body.append(node("p",live.error,"alarm"));
  if(link?.degraded)body.append(node("p",link.degraded,"stop"));
  if(!link?.frames){body.append(node("p","暂无采样","muted"));return}
  const rows=node("dl");
  for(const [key,value] of [
    ["RTT P50",linkValue(link.p50,1," ms")],["RTT P95",linkValue(link.p95,1," ms")],
    ["平均排队",linkValue(link.queueMs,1," ms")],["最长排队",linkValue(link.maxQueueMs,0," ms")],
    ["帧率",linkValue(link.fps,1," 帧/s")],["寄存器吞吐",linkValue(link.rps,1," 寄存器/s")],
    ["合并节省",linkValue(link.mergeRate,0,"%")],["超时率",linkValue(link.timeoutRate,1,"%")],
    ["失败 / 总帧",linkValue(link.errors)+" / "+linkValue(link.frames,0," 帧")]
  ])rows.append(node("dt",key),node("dd",value,"mono"));
  body.append(rows);
}
function trafficSummary(device,live){
  const line=button("",()=>{
    const body=node("div",null,"link-detail");
    body.dataset.linkDetail=device.id;
    renderTrafficDetail(body);
    dialog("通讯诊断 · "+device.name,[body],null);
  });
  line.className="link-stats";
  line.dataset.linkStats=device.id;
  line.dataset.error=live.online?"":live.error||"";
  line.setAttribute("aria-haspopup","dialog");
  const heading=node("span",null,"link-title");
  heading.append(node("span"),"详情",icon("next"));
  line.append(heading);
  for(const label of ["RTT P95","超时率","失败帧"]){
    const cell=node("span",label,"link-metric");
    cell.append(node("strong"));
    line.append(cell);
  }
  renderTraffic(line);
  return line;
}
function renderTraffic(line){
  const link=state.diagnostics?.[line.dataset.linkStats], s=link?.frames?link:null;
  const warning=link?.pulseWarning || line.dataset.error || link?.degraded;
  const title=line.querySelector(".link-title span");
  title.textContent=warning || (s?"通讯诊断":"通讯诊断 · 暂无采样");
  title.className=warning?(link?.pulseWarning || line.dataset.error?"alarm":"stop"):"muted";
  line.title=warning || "查看通讯诊断";
  const [rtt,timeouts,failed]=line.querySelectorAll("strong");
  rtt.textContent=linkValue(s?.p95,1," ms");
  timeouts.textContent=linkValue(s?.timeoutRate,1,"%");
  failed.textContent=linkValue(s?.errors);
  timeouts.classList.toggle("stop",s?.timeoutRate>0);
  failed.classList.toggle("stop",s?.errors>0);
}
function intervalText(key) {
  const p=state.cadence;
  return p?.key===key && p.count?p.mean+" / "+p.max+" ms":"等待连续采样";
}
function mergeReadings(rows,patch) {
  const changes=new Map(patch.map(row=>[row.key,row]));
  return changes.size ? rows.map(row=>changes.get(row.key)||row) : rows;
}
function olderReadings(version,current){
  const [p,r]=String(version).split("-").map(Number);
  const [point,reading]=String(current).split("-").map(Number);
  return p<point || p===point && r<reading;
}
const liveFeed=createReadingStream(frame=>{
  if(!csrf || !state?.cursor || document.hidden || rawVar || !["mes","variables"].includes(page))return;
  const cursor=state.cursor.split(".");
  if(frame.version && frame.revision===state.revision &&
     (cursor[3]===frame.version || olderReadings(frame.version,cursor[3])))return;
  if(frame.refresh || frame.revision!==state.revision || (frame.readingPatch && frame.prior!==cursor[3])){
    refresh(false);
    return;
  }
  if(CSS.supports("selector(select:open)") && document.querySelector("#content select:open"))return;
  const previous=state;
  cursor[3]=frame.version;
  state={...state,cursor:cursor.join("."),readings:frame.readings||mergeReadings(state.readings,frame.readingPatch)};
  if(frame.mes && state.mes)state.mes={...state.mes,...frame.mes};
  if(!refreshLivePage(previous))render();
});
function syncFeed(){
  liveFeed.sync(!netLost && !document.hidden && !rawVar && (page==="mes" || page==="variables") ? csrf : "");
}
async function refresh(force=false) {
  // Periodic polls can skip a tick. A save must wait for a fresh snapshot before closing the editor.
  if (!force && pendingRefresh) return;
  while (pendingRefresh) await pendingRefresh;
  if (!csrf) return;
  if (!force && CSS.supports("selector(select:open)") && document.querySelector("#content select:open")) return;
  pendingRefresh = readSnapshot(force);
  try {
    await pendingRefresh;
  } finally {
    pendingRefresh = null;
  }
}
async function readSnapshot(force) {
  const seq = serial;
  try {
    const query = rawVar ? "?raw=" + encodeURIComponent(rawVar) : page==="settings" ? "?settings=1" : "";
    const next = await api("state" + query, undefined, true, force ? "" : lastEtag);
    if (seq !== serial || !csrf) return;
    setDisconnected(false);
    if (next && next.notModified) return;
    lastEtag = next.__etag || "";
    delete next.__etag;
    // The server only sends sections changed since this client's last applied snapshot.
    const previous = state;
    // A slow HTTP snapshot may finish behind a newer pushed reading.
    if(next.cursor && previous?.cursor && previous.revision===next.revision){
      const incoming=next.cursor.split("."),current=previous.cursor.split(".");
      if(incoming[0]===current[0] && olderReadings(incoming[3],current[3])){
        incoming[3]=current[3];
        next.cursor=incoming.join(".");
        delete next.readingPatch;
        next.readings=previous.readings;
        if(next.mes && previous.mes)Object.assign(next.mes,{lines:previous.mes.lines,overview:previous.mes.overview});
      }
    }
    if(next.readingPatch && next.partial && previous){
      next.readings=mergeReadings(previous.readings,next.readingPatch);
      delete next.readingPatch;
    }
    state = next.partial ? { ...state, ...next } : next;
    const linkDetail=D.open && D.querySelector("[data-link-detail]");
    if(linkDetail && (next.diagnostics || next.devices || next.config))renderTrafficDetail(linkDetail);
    // Retire only our own acceptance notice once the final receipt is available.
    if(noticeTicket && state.receipts?.some(r=>r.ticket===noticeTicket && r.status!=="等待应答"))say("");
    const waiting=mesParamSends.size;
    for (const [key, sent] of mesParamSends) {
      if (!sent.ticket) continue;
      const receipt = state.receipts.find(r => r.ticket === sent.ticket);
      if (receipt && receipt.status !== "等待应答") {
        if (receipt.status === "成功" && mesParamDrafts.get(key) === sent.value) mesParamDrafts.delete(key);
        mesParamSends.delete(key);
      } else if (state.receipts.length && state.receipts[0].ticket > sent.ticket) {
        mesParamSends.delete(key);
      }
    }
    auth(true);
    // A reading tick must not replace the user's input, text selection or an open picker.
    if (!force && waiting===mesParamSends.size && previous && previous.revision===state.revision && refreshLivePage(previous)) {
      updateShell();
      return;
    }
    render();
    if (page === "variables" && incomingTemplate) {
      const template = state.config.templates.find(t => t.id === incomingTemplate);
      incomingTemplate = "";
      if (template) applyTemplate(template);
      else say("链接中的模板已移除");
    }
  } catch (e) {
    if (e instanceof TypeError || /Failed to fetch|NetworkError/i.test(String(e.message))) {
      setDisconnected(true, "网络或宿主不可达");
    } else {
      say(e.message);
    }
  }
}
function refreshLivePage(previous) {
  const same=(a,b)=>a===b || JSON.stringify(a)===JSON.stringify(b);
  if(page==="lines" || page==="templates")return true;
  if(page==="log"){
    if(frozenLog){
      const since=Math.max(0,state.logSequence-frozenAt);
      const counter=el("frozenCount");
      if(counter && counter.textContent!==String(since))counter.textContent=since;
      return true;
    }
    return state.logs===previous.logs && state.logSequence===previous.logSequence;
  }
  if(!same(previous.devices,state.devices))return false;
  if(page==="devices"){
    if(previous.diagnostics!==state.diagnostics)
      for(const line of document.querySelectorAll("[data-link-stats]")) renderTraffic(line);
    return true;
  }
  if(page==="settings")return previous.access && same(previous.access,state.access);
  if(page==="mes"){
    const mes=state.mes, prior=previous.mes;
    // Commands and alarms always follow the live snapshot, even with readings frozen.
    if(!mes || !prior || el("alarms").open ||
       !["activeAlarms","history","holds","pendingGroups","pendingLines","parameterTasks","lines"].every(k=>same(prior[k],mes[k])))return false;
    if(prior.lastOutcome!==mes.lastOutcome)updateMesOutcome(mes.lastOutcome);
    if(!frozenMes){
      if(!["stations","solos","running","offline","live","period"].every(k=>prior.overview?.[k]===mes.overview?.[k]))return false;
      paintMesReadings(state);
    }
    return true;
  }
  if(page!=="variables" || rawVar || !same(previous.receipts,state.receipts))return false;
  const timing=variableCells.get(selectedVariable)?.detail?.timing;
  if(previous.cadence!==state.cadence){
    if(timing)timing.textContent=intervalText(selectedVariable);
    const detail=D.open && D.querySelector("[data-period-key]");
    if(detail && detail.dataset.periodKey===selectedVariable)detail.textContent=intervalText(selectedVariable);
  }
  if(previous.readings!==state.readings){
    const latest=new Map(state.readings.map(r=>[r.key,r]));
    if(variableView==="error"){
      const failures=rows=>rows.filter(r=>r.error).map(r=>r.key);
      if(!same(failures(previous.readings),failures(state.readings)))return false;
    }
    for(const [key,cells] of variableCells) paintReading(cells,latest.get(key));
    variableTooltip.update();
  }
  return true;
}
async function act(kind, args = {}, revision = state.revision) {
  const r = await api("action", { ...args, kind, revision });
  say(r.message,kind==="command"?r.ticket:0);
  lastEtag = "";
  await refresh(true);
  return r;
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
async function confirmCommand(command, line, station = "", alarmScope) {
  const revision = state.revision;
  const args = {line, station, alarmScope};
  const preview = await api("action", {...args, kind: command+"Preview", revision});
  const reset = command==="reset", title = reset?"确认复位":"确认启动";
  dialog(title, [
    node("h3", preview.scope),
    ...preview.points.map(point => node("p", point)),
    node("p", reset?"复位可能清除设备已锁存的故障。请确认故障原因已排除，设备可以安全复位。":"将向现场设备下发，请确认设备周围安全。")
  ], () => act("command", {...args, command, confirmed: true}, revision), title);
  el("cancel").focus();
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
function getRead(key) {
  return state.readings.find((v) => v.key === key);
}
function title(name, ...items) {
  const row = node("div", null, "toolbar");
  row.append(node("h1", name), actions(...items));
  return row;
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
    const savedAddress = splitTcpEndpoint(serialAtOpen ? "" : originalEndpoint);
    const [hostLabel, host] = field("设备 IP / 主机名", savedAddress.host);
    const [tcpPortLabel, tcpPort] = field("TCP 端口", savedAddress.port);
    const hint = node("p", "", "muted");
    host.name = "tcpHost";
    tcpPort.name = "tcpPort";
    host.placeholder = "例如 192.168.1.50 或 scanner.local";
    tcpPort.inputMode = "numeric";
    hint.setAttribute("aria-live", "polite");
    fields.push(hostLabel, tcpPortLabel, hint);
    add("station", "站号", next.station || "1");
    add("order", "字节序", next.order || "ABCD", [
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
      inputs.station.parentNode.hidden=inputs.order.parentNode.hidden=isRawProtocol(protocol);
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
      const parts=splitTcpEndpoint(host.value);
      if(parts.port && !tcpFields(protocolProfile(inputs.protocol.value),host.value,tcpPort.value).error){
        host.value=parts.host;tcpPort.value=parts.port;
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
        if(changed)inputs.order.value=result.order;showMedia();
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
        d.name + " · " + d.endpoint + (!isRawProtocol(d.protocol) && d.station && d.station !== "—" ? " · 站 " + d.station : ""),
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
      const raw=inputs.kind.value==="自由协议";
      for(const k of ["rxStart","rxEnd","txStart","txEnd"])inputs[k].parentNode.hidden=!raw;
      for(const k of ["address","access","unit","period","decimals","byteLength","poll"])inputs[k].parentNode.hidden=raw;
      inputs.byteLength.disabled=Object.hasOwn(fixedBytes,inputs.kind.value);
      inputs.poll.disabled=inputs.access.value==="WO";explain()
    };
    inputs.kind.onchange=()=>{inputs.byteLength.value=variableBytes({kind:inputs.kind.value});inputs.decimals.value=0;syncFields()};
    inputs.access.onchange=syncFields;inputs.address.oninput=explain;inputs.deviceId.onchange=explain;syncFields();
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
function devicePage() {
  const statuses=["在线","未连接","连接中","重连中","连接失败"];
  const liveById=new Map(state.devices.map(d=>[d.id,d]));
  const matched=state.config.devices.filter(d=>[d.id,d.name,d.protocol,d.endpoint].join(" ").toLowerCase().includes(search.trim().toLowerCase()));
  const matchesStatus=(d,status)=>!status||(liveById.get(d.id)?.status||"未连接")===status;
  const filters=switcher(["",...statuses].map(s=>[s,(s||"全部")+" "+matched.filter(d=>matchesStatus(d,s)).length]),deviceStatus,value=>{
    deviceStatus=value;filterResults();
  });
  [...filters.children].forEach((button,index)=>{
    if(index)button.dataset.status=statuses[index-1];
  });
  el("tools").append(filters);
  const filtered=matched.filter(d=>matchesStatus(d,deviceStatus));
  const bulk=open=>{
    const ids=filtered.filter(d=>["未连接","连接失败"].includes(liveById.get(d.id)?.status||"未连接")===open).map(d=>d.id);
    if(!ids.length){say("当前范围没有可操作设备");return}
    confirmAction(open?"批量连接":"批量断开","对当前筛选中的 "+ids.length+" 台设备执行此操作？","batchConnection",{ids,online:open});
  };
  const add=()=>recordForm("devices");
  const goVars=id=>{variableRoute=id;variableView="";return navigatePage("variables",true)};
  const connect=operateButton("连接筛选设备",()=>bulk(true)),disconnect=operateButton("断开筛选设备",()=>bulk(false));
  connect.disabled=!filtered.some(d=>["未连接","连接失败"].includes(liveById.get(d.id)?.status||"未连接"));
  disconnect.disabled=!filtered.some(d=>["在线","连接中","重连中"].includes(liveById.get(d.id)?.status));
  panel.append(title(tabs.devices,
    moreActions(button("变量配置",()=>goVars("")),button("刷新",()=>refresh(true)),...controls()),
    configPrimary("＋ 添加设备",add)));
  el("tools").append(actions(connect,disconnect));
  const grid=node("div",null,"device-grid");
  for(const d of filtered){
    const live=liveById.get(d.id)||{},open=["在线","重连中","连接中"].includes(live.status);
    const card=node("article",null,"device-card");
    const heading=node("div",null,"card-heading");
    heading.dataset.protocol=d.protocol;
    const name=node("div");
    name.append(node("strong",d.name),node("small",d.protocol,"mono"));
    name.title=d.name+" · "+d.protocol;
    const tone=live.online?"run":live.status==="连接失败"?"alarm":open?"stop":"offline";
    heading.append(name,badge(live.status||"未连接",tone));
    const facts=node("dl");
    const detail=(k,v)=>{
      const value=node("dd",v,"mono");
      value.title=String(v);
      facts.append(node("dt",k),value);
    };
    detail("路由 ID",d.id);
    detail("连接端点",d.endpoint);
    if(isRawProtocol(d.protocol))detail("传输方式",protocolProfile(d.protocol).modes?.[0]==="tcp"?"TCP 客户端":"串口");
    else {
      const profile=protocolProfile(d.protocol);
      if(profile.slot>=0)detail("机架 / 槽位",(d.rack??0)+" / "+(d.slot??profile.slot));
      else detail("站号",d.station??"—");
      detail("字节序",d.order||"—");
    }
    card.append(heading,facts,trafficSummary(d,live));
    const buttons=actions(
  operateButton(live.status==="重连中"?"停止重连":live.status==="连接中"?"取消连接":open ? "断开" : "连接", () =>
    confirmAction(
      d.name,
      open ? "断开这台设备？" : "连接这台设备？",
      open ? "disconnect" : "connect",
      { id: d.id },
    ),
  ),
  button("变量",()=>goVars(d.id)),
  configButton("编辑", () => recordForm("devices", d)),
  configButton("删除", () =>{
    const revision=state.revision,rows=state.config.variables.filter(v=>v.deviceId===d.id);
    const box=node("input");box.type="checkbox";box.checked=true;
    const option=node("label","同时删除 "+rows.length+" 条变量");option.prepend(box);
    dialog("删除设备",[node("p",d.name),option],()=>act("removeDevice",{id:d.id,confirmed:true,removeVariables:box.checked},revision),"确认删除");
  }),
);
    if(!open)buttons.firstChild.classList.add("primary");
    card.append(buttons);
    grid.append(card);
  }
  if(!filtered.length&&state.config.devices.length)panel.append(actions(node("p","没有匹配的设备","muted"),
    button("清除筛选",()=>{search="";deviceStatus="";filterResults()})));
  if(!search.trim() && !deviceStatus){
    const more=configPrimary("添加设备路由",add,"add-card");
    more.prepend(icon("add"));
    grid.append(more);
  }
  panel.append(grid);
}

const writes=new Map(), variableCells=new Map();
function paintReading(cells,r) {
  const {value,age,online,unit,detail}=cells;
  cells.reading=r;
  const hasValue=r?.value!=null && r.value!=="";
  const status=r?.error?"异常":r?.stale?"陈旧":"";
  const text=(status?status+" ":"")+(hasValue?r.value+(unit&&!r.error?" "+unit:""):"—");
  const tone=r?.error?"alarm":!online?"offline":r?.stale?"stop":"";
  const elapsed=!online?"离线":r?.error?"失败":r?.awaitingRead||!hasValue?"待读取":r?.age||"—";
  if(value.textContent!==text)value.textContent=text;
  if(age.textContent!==elapsed)age.textContent=elapsed;
  if(value.dataset.tone!==tone){
    value.className="reading mono "+tone;
    age.className=tone||"muted";
    value.dataset.tone=tone;
  }
  if(age.title!==(r?.updated||""))age.title=r?.updated||"";
  if(detail){
    if(detail.value.textContent!==text)detail.value.textContent=text;
    if(detail.age.textContent!==elapsed)detail.age.textContent=elapsed;
    const updated=r?.updated||"—";
    if(detail.updated.textContent!==updated)detail.updated.textContent=updated;
    if(detail.box.dataset.tone!==tone)detail.box.dataset.tone=tone;
  }
}
// The inspector is another view of the selected row. Only explicit actions read or write a device.
function variableInspector(box,v,device,cells) {
  const name=node("h2",v.name);
  const current=node("div",null,"point-current");
  const facts=node("dl");
  function item(label,text){
    const field=node("dd",text??"—");
    facts.append(node("dt",label),field);
    return field;
  }
  item("设备",device?.name||v.deviceId);
  item("连接端点",device?.endpoint);
  const raw=v.kind==="自由协议";
  if(!raw)item("地址",v.address);
  item("数据类型",raw?v.kind:v.kind+" · "+variableBytes(v)+" B");
  if(!raw){
    item("读写权限",({RW:"读写",RO:"只读",WO:"只写"})[v.access]||v.access);
    if(v.decimals)item("小数位",v.decimals);
    if(v.unit)item("单位",v.unit);
  }
  if(!raw && v.access!=="WO"){
    const age=node("span"),value=node("strong");
    current.append(actions(node("span","当前值"),age),value);
    item("轮询周期",v.poll?v.period+" ms":"已关闭");
    const timing=v.poll?item("实测均值 / 最慢",intervalText(v.key)):null;
    cells.detail={box:current,value,age,timing,updated:item("最近更新","—")};
    paintReading(cells,cells.reading);
  }
  if(v.templateName)item("寄存器模板",v.templateName);
  box.replaceChildren(node("h3","变量详情"),name);
  if(current.childElementCount)box.append(current);
  if(canTrend(v))box.append(styledButton("趋势与历史",()=>openTrend(v),"trend-entry"));
  box.append(facts);
  if(v.note)box.append(node("p",v.note,"muted"));
  box.scrollTop=0;
}
function writeCell(v,device,online) {
  if(v.kind==="自由协议")return configButton("收发",()=>openRaw(v));
  if(!canOperate() || v.access==="RO")return node("small","只读");
  const input=node("input");
  input.id="write-"+v.key;
  input.setAttribute("aria-label","写入 "+v.name);
  input.autocomplete="off";
  input.placeholder="输入新值";
  input.value=writes.get(v.key)||"";
  const send=operateButton("写入",()=>{
    const value=input.value,revision=state.revision;
    if(!value.trim()||!online)return;
    dialog("确认写入",[node("p",device.name+" · "+v.name+" · "+v.address),node("p","写入值　"+value,"metric")],
      ()=>act("write",{id:v.key,value,confirmed:true},revision),"确认写入");
  },"write-btn");
  send.title=online?"确认后写入":"设备连接后可写入";
  const sync=()=>{send.disabled=!online||!input.value.trim()};
  input.oninput=()=>{if(input.value)writes.set(v.key,input.value);else writes.delete(v.key);sync()};
  input.oncompositionstart=()=>{input.dataset.composing="1"};
  input.oncompositionend=()=>{delete input.dataset.composing};
  input.onkeydown=e=>{
    if(e.key!=="Enter" || e.isComposing)return;
    e.preventDefault(); // Do not pass the same Enter through to the focused dialog button.
    if(!e.repeat)send.click();
  };
  sync();
  const box=actions(input,send);box.classList.add("write-cell");return box;
}
async function inspectPoint(deviceId,key) {
  if (!state.config.variables.some(v=>v.deviceId===deviceId && v.key===key && v.access!=="WO")) {
    say("监控项已变更，请检查产线配置");
    return;
  }
  inspectedPoint={deviceId,key,top:panel.scrollTop,flows:new Map(
    [...panel.querySelectorAll(".flow-strip")].map(strip=>[strip.dataset.line,strip.scrollLeft]))};
  selectedVariable=key;
  variableRoute=deviceId;
  variableView="";
  await navigatePage("variables",true);
  panel.querySelector(".inspected-variable")?.scrollIntoView({block:"center",inline:"nearest"});
}
function variablePage() {
  const routes=state.config.devices.map(d=>[d.id,state.config.devices.some(other=>other.id!==d.id&&other.name===d.name)?d.name+" · "+d.id:d.name]);
  for(const id of new Set(state.config.variables.map(v=>v.deviceId)))if(id && !routes.some(d=>d[0]===id))routes.push([id,id+"（残留）"]);
  if(!routes.some(d=>d[0]===variableRoute))variableRoute="";
  const [route,picker]=field("设备",variableRoute,[["","全部设备"],...routes]);
  picker.onchange=()=>{variableRoute=picker.value;filterResults()};
  const [filterLabel,filter]=field("筛选",variableView,[["","全部"],["poll","已启用轮询"],["error","错误"]]);
  filter.onchange=()=>{variableView=filter.value;filterResults()};
  const scope=state.config.variables.filter(v=>!variableRoute||v.deviceId===variableRoute);
  const readings=new Map(state.readings.map(r=>[r.key,r]));
  const term=search.trim().toLowerCase();
  const byId=new Map(state.config.devices.map(d=>[d.id,d]));
  const shown = scope.filter(v=>[v.name,v.address,v.deviceId,byId.get(v.deviceId)?.name].join(" ").toLowerCase().includes(term)
    && (!variableView||(variableView==="poll"?v.poll:readings.get(v.key)?.error)));
  panel.append(
    title(
      tabs.variables,
      ...(inspectedPoint?[button("返回 MES 监控",()=>navigatePage("mes",true))]:[]),
      moreActions(button("管理设备",()=>navigatePage("devices",true)),configButton("批量改地址",()=>rewriteAddresses(scope)),...controls()),
      operateButton("批量读取", async () => {
        const revision = state.revision,
          readable = shown.filter(
            (v) => v.access !== "WO" && v.kind !== "自由协议",
          );
        let accepted = 0;
        for (const v of readable) {
          try {
            await api("action", { kind: "read", id: v.key, revision });
            accepted++;
          } catch {
            if (!csrf) return;
          }
        }
        say("已受理 " + accepted + " / " + readable.length + " 个读取请求");
        await refresh();
      }),
      configPrimary("＋ 添加变量", () => recordForm("variables")),
    ),
  );
  route.className="compact-route";
  el("tools").append(route,filterLabel,node("small",shown.length+" 个变量 · "+shown.filter(v=>v.poll).length+" 轮询","variable-count"));
  if(term || variableView)el("tools").append(styledButton("清除筛选",()=>{search="";variableView="";filterResults()},"clear-filter"));
  const layout=node("div",null,"split variable-layout"),body=node("div",null,"table-body");
  layout.append(deviceList(routes),body);panel.append(layout);
  const owned=variableRoute?scope.filter(v=>v.templateId||v.templateName):[];
  if (variableRoute && state.config.devices.some(d=>d.id===variableRoute)) {
    const templates = state.config.templates;
    const linked = templates.find(t=>owned.some(v=>v.templateId===t.id || (!v.templateId&&v.templateName===t.name)));
    if (templates.length) {
      const [label,select] = field("模板",linked?.id || "",[["","选择模板"],...templates.map(t=>[t.id,t.name])]);
      select.onchange = () => {
        const tpl = templates.find(t=>t.id===select.value);
        select.value = linked?.id || "";
        if (tpl) applyTemplate(tpl,variableRoute);
      };
      el("tools").append(label);
      if (linked) el("tools").append(configButton("重新同步模板",()=>applyTemplate(linked,variableRoute)));
    } else el("tools").append(configButton("新建模板",()=>templateForm(null)));
  }
  if(owned.length)el("tools").append(configButton("解除模板",()=>{
    const keys=new Set(owned.map(v=>v.key)),revision=state.revision;
    dialog("解除设备模板",[node("p","将删除此设备的 "+keys.size+" 条模板变量。")],
      ()=>configureRows("variables",state.config.variables.filter(v=>!keys.has(v.key)),revision),"确认解除");
  }));
  const onlineIds=new Set(state.devices.filter(d=>d.online).map(d=>d.id));
  const list=table(
      ["变量名称", "地址", "数据类型", "当前值", "更新 / 轮询周期", "写入", "操作"],
      shown.map((v) => {
        const d=byId.get(v.deviceId),r=readings.get(v.key),ops=[];
        if(v.kind!=="自由协议" && v.access!=="WO"){
          const read=operateButton("读取",()=>act("read",{id:v.key}));
          read.disabled=!onlineIds.has(v.deviceId);
          ops.push(read);
        }
        ops.push(configButton("编辑", () => editVariable(v)));
        if (!v.templateId)
          ops.push(
            configButton("删除", () => {
              const revision = state.revision;
              dialog(
                "删除变量",
                [node("p", v.name + " · " + v.address)],
                () =>
                  configureRows(
                    "variables",
                    state.config.variables.filter((x) => x.key !== v.key),
                    revision,
                  ),
                "确认删除",
              );
            }),
          );
        const name=node("strong",v.name);
        if(inspectedPoint?.key===v.key && inspectedPoint.deviceId===v.deviceId)name.className="inspected-variable";
        const readable=v.kind!=="自由协议" && v.access!=="WO";
        const value=readable ? button("",()=>{
          if(!v.poll)return variableTooltip.details(value);
          const stat=node("strong",intervalText(v.key),"mono");
          stat.dataset.periodKey=v.key;
          variableTooltip.details(value,actions(node("span","实测均值 / 最慢"),stat));
        }) : node("strong");
        const cells={value,age:node("span"),online:onlineIds.has(v.deviceId),unit:v.unit};
        variableCells.set(v.key,cells);
        paintReading(cells,r);
        const source=node("div",null,"point-source");
        source.append(name,node("small",d?.name||v.deviceId));
        if(readable){
          const info=()=>({point:v,value:value.textContent,error:!!cells.reading?.error,
            diagnostic:!cells.online?"设备离线":!v.poll?"未开启轮询":"",
            action:"点击读数查看完整内容"});
          variableTooltip.bind(value,info);
          variableTooltip.bind(source,info);
        }
        const kind=node("div",null,"point-type");
        kind.dataset.kind=v.kind;
        kind.append(node("span",v.kind));
        if(v.kind!=="自由协议")kind.append(node("small",variableBytes(v)+" B"));
        const poll=configButton(v.poll?v.period+" ms":"已关闭",()=>configureRows("variables",state.config.variables.map(x=>x.key===v.key?{...x,poll:!x.poll}:x),state.revision));
        poll.title=(v.poll?"关闭":"开启")+"轮询 · "+v.name+" · "+v.period+" ms";
        poll.setAttribute("aria-label",poll.title);
        poll.setAttribute("aria-pressed",String(!!v.poll));
        return [
          source,
          node("span",v.address||"—","point-address mono"),
          kind,
          cells.value,
          v.kind==="自由协议"||v.access==="WO"?"—":actions(cells.age,poll),
          writeCell(v,d,!!d&&onlineIds.has(v.deviceId)),
          actions(...ops),
        ];
      }),
  );
  list.classList.add("variable-table");
  if(!shown.length)list.querySelector("td").textContent=term||variableView?"没有匹配的变量，请更换关键词或清除筛选":"当前设备暂无变量";
  else {
    const inspector=node("aside",null,"point-detail");
    inspector.setAttribute("aria-label","变量详情");
    layout.append(inspector);
    const rows=list.querySelectorAll("tr:has(td)");
    let active=-1;
    function select(index){
      if(index===active || !shown[index])return;
      if(active>=0){
        rows[active].removeAttribute("aria-current");
        rows[active].tabIndex=-1;
        delete variableCells.get(shown[active].key).detail;
      }
      const v=shown[index];
      selectedVariable=v.key;
      active=index;
      rows[index].setAttribute("aria-current","true");
      rows[index].tabIndex=0;
      variableInspector(inspector,v,byId.get(v.deviceId),variableCells.get(v.key));
    }
    rows.forEach((row,index)=>{
      row.tabIndex=-1;
      row.addEventListener("focusin",()=>select(index));
      row.onclick=()=>select(index);
      row.onkeydown=event=>{
        if(event.target!==row || !["ArrowDown","ArrowUp"].includes(event.key))return;
        event.preventDefault();
        const next=rows[index+(event.key==="ArrowDown"?1:-1)];
        if(next){next.focus({preventScroll:true});next.scrollIntoView({block:"nearest"})}
      };
    });
    select(Math.max(0,shown.findIndex(v=>v.key===selectedVariable)));
  }
  body.append(list);
  if (state.receipts.length) {
    body.append(
      node("h2", "本会话读写回执"),
      table(
        ["请求", "状态", "时间", "详情"],
        state.receipts
          .slice()
          .reverse()
          .map((r) => [r.label, r.status, r.time, r.detail]),
      ),
    );
  }
}
let rawVar = "";
function openRaw(v) {
  rawVar = v.key;
  render();
}
function rawOptions(v) {
  const rev=state.revision,fields=[],values={};
  for(const [key,name] of [["rxStart","接收起始符"],["rxEnd","接收结束符"],["txStart","发送起始符"],["txEnd","发送结束符"]]){
    const [label,input]=field(name,v[key]||"");input.placeholder="HEX 或 text:文本";fields.push(label);values[key]=input;
  }
  for(const [key,name,options] of [["rxHex","接收格式",[["0","UTF-8"],["1","HEX"]]],["txHex","发送格式",[["0","UTF-8"],["1","HEX"]]],["split","按分隔符分条",[["1","开启"],["0","关闭"]]]]){
    const [label,input]=field(name,(key==="split"?v[key]!==false:!!v[key])?"1":"0",options);fields.push(label);values[key]=input;
  }
  const payload=node("textarea");payload.value=v.payload||"";const draft=node("label","待发送数据");draft.append(payload);fields.push(draft);
  dialog("收发设置",fields,()=>{
    const next={...v,payload:payload.value};
    for(const [key,input] of Object.entries(values)){
      if(["rxHex","txHex","split"].includes(key))next[key]=input.value==="1";
      else {const m=input.value;if(!/^text:/i.test(m)&&!/^(?:[\da-f]{2})*$/i.test(m.replace(/\s/g,"")))throw Error("请填写完整 HEX 字节或 text:文本");next[key]=m}
    }
    return configureRows("variables",state.config.variables.map(r=>r.key===v.key?next:r),rev)
  });
}
function rawPanel() {
  const v = state.config.variables.find((x) => x.key === rawVar),
    r = state.raw;
  if (!v) {
    rawVar = "";
    return;
  }
  panel.append(
    title(
      v.name + " · 自由协议",
      button("返回变量", async () => {
        if (r?.active && r.key === v.key) await act("rawStop", { id: v.key });
        rawVar = "";
        render();
      }),
    ),
  );
  const owned = r?.active && r.key === v.key;
  panel.append(
    node("p", (r?.feedback || "未开启") + (owned?" · 已接收 "+(r.bytes||0)+" 字节":"")),
    node("pre", (owned?(v.rxHex?r.hex:r.text):getRead(v.key)?.value) || "等待报文"),
    actions(
      configButton(owned ? "停止收发" : "开始收发", () =>
        act(owned ? "rawStop" : "rawStart", { id: v.key }),
      ),
      configButton("收发设置",()=>rawOptions(v)),
      ...(owned?[configButton("清空显示",()=>act("rawClear",{id:v.key}))]:[]),
      ...(owned?[configButton("发送", () => {
        const [l, i] = field("发送内容", v.payload||""),
          [fl, fi] = field("格式", v.txHex?"hex":"text", ["text", "hex"]);
        const rev = state.revision;
        dialog(
          v.name + " · 发送",
          [l, fl],
          () =>
            act(
              "rawSend",
              {
                id: v.key,
                value: i.value,
                hex: fi.value === "hex",
                confirmed: true,
              },
              rev,
            ),
          "确认发送",
        );
      })]:[]),
    ),
  );
}
function duration(ms) {
  const seconds = Math.floor((ms || 0) / 1000);
  return [
    Math.floor(seconds / 3600),
    Math.floor(seconds / 60) % 60,
    seconds % 60,
  ]
    .map((n) => String(n).padStart(2, "0"))
    .join(":");
}
let frozenMes=null, allSolosOpen=true;
const soloVisibility=new Map();
const mesCells=[];
function monitorValue(key,owner,tag,row,metric,diagnostic=""){
  const field=node(tag);
  const cell={key,owner,field,row};
  mesCells.push(cell);
  variableTooltip.bind(row,()=>({
    point:cell.point,heading:metric.name||metric.label||cell.point.name,
    value:[field.textContent,!cell.status && (metric.unit??cell.point.unit)].filter(Boolean).join(" "),
    diagnostic:[diagnostic,cell.status].filter(Boolean).join(" · "),error:cell.error,
    action:row.tagName==="BUTTON"?(frozenMes?"查看变量实时详情，监控页保持冻结":"点击查看变量详情"):""
  }));
  return field;
}
// The channel already owns the connection. This read-only card only consumes MES snapshots.
function soloChannel(deviceName,point){
  if(!point)return node("div","未配置自由协议通道","solo-empty");
  const card=node("div",null,"solo-channel");
  const name=node("span",point.name,"channel-name"),caption=node("span"),stamp=node("time");
  name.title=point.name;
  const heading=node("div",null,"channel-heading");
  heading.append(name,caption,stamp);
  const preview=node("span"),mode=node("span"),size=node("span");
  const footer=node("div",null,"channel-meta");
  footer.append(mode,size);
  let current,history;
  const show=styledButton("",()=>{
    // Snapshot the selected packet so new frames cannot replace text being read or copied.
    const packet=node("div",null,"packet-detail");
    packet.append(node("strong",deviceName+" · "+point.name),
      node("div",[stamp.textContent,mode.textContent,size.textContent].join(" · "),"muted"),
      node("pre",current.value || "空报文"));
    dialog(history?"历史报文":"完整报文",[packet],null);
  },"channel-preview");
  show.setAttribute("aria-label","查看完整报文 · "+point.name);
  show.setAttribute("aria-haspopup","dialog");
  show.append(preview,icon("next"));
  card.append(heading,show,footer);
  mesCells.push({key:point.key,owner:point.deviceId,paintFrame(r,online){
    const received=r?.observedAt>0;
    const past=received && (!online || !!r.stale);
    if(history===past && current===r)return;
    current=r;
    history=past;
    card.classList.toggle("is-history",past);
    caption.textContent=past?"上次接收":"最近接收";
    const at=received?new Date(r.observedAt):null;
    stamp.textContent=at?(r.updated || at.toTimeString().slice(0,8))+"."+String(at.getMilliseconds()).padStart(3,"0"):"—";
    const hex=received ? r.rawHex??point.rxHex : point.rxHex;
    mode.textContent=(past?"历史数据 · ":"")+(hex?"HEX":"文本");
    size.textContent=received && r.rawBytes>=0?r.rawBytes+" B":"—";
    show.disabled=!received;
    preview.textContent=!received?"暂无接收数据":!r.value?"空报文":
      r.value.slice(0,128).replace(/\r\n|[\r\n\u2028\u2029]/g,"↵").replace(/\t/g,"⇥");
  }});
  return card;
}
function soloMetrics(deviceId,metrics,variables){
  const grid=node("div",null,"solo-metrics");
  for(const m of metrics){
    const point=variables.find(v=>v.key===m.variableKey && v.deviceId===deviceId);
    const row=point && point.access!=="WO" ? button("",()=>inspectPoint(deviceId,point.key)) : node("div");
    const unit=m.unit??point?.unit;
    const reading=node("span",null,"solo-reading");
    reading.append(monitorValue(m.variableKey,deviceId,"strong",row,m));
    if(unit)reading.append(node("small",unit));
    row.append(node("span",m.label||point?.name||"变量已失效"),reading);
    grid.append(row);
  }
  return grid;
}
function paintMesReadings(snap){
  const points=new Map(snap.config.variables.map(v=>[v.key,v]));
  const online=new Set(snap.devices.filter(d=>d.online).map(d=>d.id));
  const readings=new Map(snap.readings.map(r=>[r.key,r]));
  for(const cell of mesCells){
    const {key,owner,field,row}=cell;
    const point=points.get(key),r=readings.get(key);
    if(cell.paintFrame){
      cell.paintFrame(point?.deviceId===owner && point.access==="RAW"?r:null,online.has(owner));
      continue;
    }
    const status=!point||point.deviceId!==owner||point.access==="WO"?"点位不可用":!online.has(owner)?"离线":
      r?.error?"读取失败":r?.stale?"读数陈旧":!r?.lastReadAt?"等待读取":"";
    const value=status?"—":String(r.lastReadValue??"—");
    const changed=field.textContent!==value;
    if(changed)field.textContent=value;
    cell.point=point?.deviceId===owner?point:{name:"点位不可用"};
    cell.status=status;
    cell.error=!!r?.error;
    if(row.dataset.status!==status)row.dataset.status=status;
  }
  variableTooltip.update();
  const feed=el("pageHead").querySelector(".feed");
  if(feed){
    const overview=snap.mes?.overview;
    const label=frozenMes?"读数已冻结":overview?.live?"采集中":overview?.period?"采集超时":"未开启轮询";
    const text=label+(overview?.latest?" · "+new Date(overview.latest).toLocaleTimeString():"");
    if(feed.textContent!==text)feed.textContent=feed.title=text;
  }
}
const flowObserver=new ResizeObserver(entries=>{
  for(const {target} of entries)target.onscroll?.();
});
function flowHeading(grid,count,heading="工艺流",caption=count+" 站"){
  const head=actions(icon("lines"),node("h3",heading),node("small",caption));
  head.classList.add("flow-heading");
  if(count<2)return head;
  const move=step=>{
    const stride=grid.children[1].offsetLeft-grid.children[0].offsetLeft;
    const current=grid.scrollLeft/stride;
    grid.scrollLeft=((step>0?Math.floor(current+0.01):Math.ceil(current-0.01))+step)*stride;
  };
  const back=button("‹",()=>move(-1)),next=button("›",()=>move(1));
  back.setAttribute("aria-label","上一工站");
  next.setAttribute("aria-label","下一工站");
  const nav=actions(back,next);
  nav.hidden=true;
  nav.className="actions flow-nav";
  grid.onscroll=()=>{
    const end=grid.scrollWidth-grid.clientWidth;
    nav.hidden=end<=1;
    back.disabled=grid.scrollLeft<=1;
    next.disabled=grid.scrollLeft>=end-1;
  };
  head.append(nav);
  flowObserver.observe(grid);
  return head;
}
function alarmItem(a) {
  const detail = button("详情", () => {
    const lines = [
      a.lineName,
      a.stationName,
      a.device,
      a.address,
      a.endpoint,
      a.code,
      a.variable ? "触发变量 · " + a.variable : "",
      a.condition ? "触发条件 · " + a.condition : "",
      a.value===undefined?"":"读值 "+a.value,
      a.waiting?"观测中断，等待新采样":"",
      a.ackedAt?"已确认 "+new Date(a.ackedAt).toLocaleString():"尚未确认",
      "持续 "+duration(Date.now()-a.raisedAt),
      a.advice,
    ].filter(Boolean);
    const details = lines.map(s => node("p", s));
    dialog(
      a.name,
      details,
      () => {},
      "关闭",
    );
  });
  return [
    a.lineName + " / " + (a.stationName || "整线"),
    [a.code, a.name].filter(Boolean).join(" · "),
    a.severity === "alarm" ? "严重" : a.severity === "warning" ? "预警" : "提示",
    new Date(a.raisedAt).toLocaleString(),
    actions(
      detail,
      a.ackedAt
        ? node("small", "已确认")
        : operateButton("确认", () => act("ack", { occurrences: [JSON.stringify([a.key,a.raisedAt])] })),
      ...(a.ackedAt?[operateButton(a.stationId?"工站复位":"整线复位",()=>confirmCommand("reset",a.lineId,a.stationId||"",{occurrence:JSON.stringify([a.key,a.raisedAt])}))]:[]),
    ),
  ];
}
function renderAlarms() {
  const drawer=el("alarms"),mes=state.mes||{},alarms=mes.activeAlarms||[];
  const pending=alarms.filter(a=>!a.ackedAt);
  const ack=operateButton("全部确认",()=>act("ack",{occurrences:pending.map(a=>JSON.stringify([a.key,a.raisedAt]))}));
  ack.disabled=!canOperate()||!pending.length;
  const header=title("活动报警 · "+alarms.length,ack,button("关闭",()=>drawer.close()));
  const content=node("div",null,"alarm-content");
  if(alarms.length&&alarms.every(a=>a.ackedAt&&a.lineId===alarms[0].lineId))
    content.append(operateButton("整线复位",()=>confirmCommand("reset",alarms[0].lineId,"",{occurrence:""})));
  for(const alarm of alarms){
    const [place,name,level,time,ops]=alarmItem(alarm);
    const card=node("article",null,"alarm-card");
    card.dataset.severity=alarm.severity;
    card.append(actions(badge(level,alarm.severity==="alarm"?"alarm":alarm.severity==="warning"?"stop":""),
      node("strong",name)),node("p",place+" · "+time,"muted"));
    if(alarm.variable)card.append(node("p",alarm.variable+" · "+(alarm.value??"—")+"  "+(alarm.condition||"")));
    if(alarm.advice)card.append(node("p",alarm.advice));
    card.append(ops);content.append(card);
  }
  if(!alarms.length)content.append(node("p","暂无活动报警","muted"));
  const history=mes.history||[];
  content.append(node("h3","恢复记录 · "+history.length));
  for(const h of history){
    const card=node("article");
    card.append(node("strong",h.name),node("p",[h.lineName,h.stationName,h.reason].filter(Boolean).join(" · ")),
      node("small",new Date(h.raisedAt).toLocaleString()+" → "+new Date(h.endedAt).toLocaleString()+" · "+duration(h.endedAt-h.raisedAt)));
    content.append(card);
  }
  drawer.replaceChildren(header,node("div",el("notice").textContent,"drawer-message"),content);
}
function openAlarms(){
  renderAlarms();
  if(!el("alarms").open)el("alarms").showModal();
}
let monitorLine="";
function lineParameterRow(line, param) {
  const key = JSON.stringify([line.id, param.id]);
  const row = node("div", null, "line-param");
  const [label, input] = field(param.name + (param.unit ? " (" + param.unit + ")" : ""), mesParamDrafts.get(key) || "");
  input.id = "line-param-" + key;
  input.className = "line-param-input";
  input.placeholder = "新值";
  input.autocomplete = "off";
  input.oncompositionstart = () => {input.dataset.composing = "1"};
  input.oncompositionend = () => {delete input.dataset.composing};
  const send = operateButton("下发", () => {
    const value = input.value, revision = state.revision;
    if (!value.trim() || mesParamSends.has(key)) return;
    const write = async confirmed => {
      if (mesParamSends.has(key)) return;
      mesParamSends.set(key, {value});syncButton();
      try {
        const response = await api("action", {kind:"parameter", line:line.id, id:param.id, value, confirmed, revision});
        mesParamSends.set(key, {value, ticket:response.ticket});
        say(response.message,response.ticket);
      } catch (error) {
        mesParamSends.delete(key);syncButton();throw error;
      }
      await refresh();
    };
    const stations = Object.values(state.mes?.lines?.[line.id]?.stations || {});
    const running = stations.filter(s => s.state === "run").map(s => s.name);
    if (!running.length) return write(false);
    dialog("确认整线下发", [
      node("p", line.name + " · " + param.name + " → " + value.trim() + (param.unit ? " " + param.unit : "")),
      node("p", "运行中：" + running.join("、")),
    ], () => write(true), "确认下发");
  });
  send.className = "primary";
  send.title="整线下发 · "+param.name;
  function syncButton() {
    const working = state.mes?.pendingLines?.includes(line.id) ||
      state.mes?.parameterTasks?.some(t=>t.line===line.id && t.param===param.id);
    send.disabled = !canOperate() || !input.value.trim() || mesParamSends.has(key) || !!working;
    send.textContent = working ? "执行中" : "下发";
  }
  input.oninput = () => {
    if (input.value) mesParamDrafts.set(key, input.value); else mesParamDrafts.delete(key);
    syncButton();
  };
  syncButton();row.append(label, send);
  return row;
}
function mesPage() {
  if(frozenMes && frozenMes.revision!==state.revision)frozenMes=null;
  const snap=frozenMes||state;
  const lines=state.config.lines,mes=state.mes||{},alarms=mes.activeAlarms||[];
  const overview=snap.mes?.overview;
  const alarmButton=styledButton(alarms.length?"活动报警 "+alarms.length:"报警记录 "+(mes.history||[]).length,openAlarms,alarms.length?"alarm-trigger":"");
  alarmButton.prepend(icon("alarm"));
  const toolbar=title(tabs.mes);
  const controls=toolbar.lastChild;
  const commands=actions();
  commands.classList.add("mes-tools");
  if(!lines.some(l=>l.id===monitorLine))monitorLine="";
  if(lines.length){
    toolbar.classList.add("mes-toolbar");
    const [,pick]=field("",monitorLine,[["","全部产线"],...lines.map(l=>[l.id,l.name])]);
    pick.setAttribute("aria-label","选择产线");
    pick.onchange=()=>{monitorLine=pick.value;render()};
    controls.append(pick);
    const freshness=node("span","","feed "+(!frozenMes&&overview?.live?"run":"stop"));
    toolbar.classList.toggle("is-frozen",!!frozenMes);
    controls.append(freshness);
    commands.append(styledButton(frozenMes?"恢复实时显示":"冻结读数",()=>{frozenMes=frozenMes?null:structuredClone(state);render()},frozenMes?"primary":""));
    if(lines.some(l=>(!monitorLine||monitorLine===l.id)&&l.solos?.length))
      commands.append(button(allSolosOpen?"收起离散设备":"展开离散设备",()=>{allSolosOpen=!allSolosOpen;soloVisibility.clear();render()}));
  }
  commands.append(alarmButton,configButton("配置产线",()=>{
    if(monitorLine)selectedItem.lines=monitorLine;
    return navigatePage("lines",true);
  }));
  controls.append(commands);
  panel.append(toolbar);
  if(el("alarms").open && !D.open)renderAlarms();
  if(!lines.length){
    panel.append(emptyPage("lines","还没有产线","在产线配置中编排工站、绑定设备和变量，保存后即可在这里监控。",
      configPrimary("配置产线",()=>navigatePage("lines",true)),button("设备管理",()=>navigatePage("devices",true))));
    return;
  }
  if(overview){
    const summary=node("div",null,"summary");
    for(const [label,value,tone] of [["产线",lines.length],["离散设备",overview.solos],["设备合计",overview.stations+overview.solos],
        ["运行中",overview.running,"run"],["离线 / 陈旧",overview.offline,overview.offline?"stop":""],["活动报警",alarms.length,alarms.length?"alarm":"run"]]){
      const stat=node("div");
      stat.append(node("small",label),node("strong",value,tone));summary.append(stat);
    }
    panel.append(summary);
  }
  for(const line of lines){
    if(!mes.holds?.some(h=>h.lineId===line.id))continue;
    const strip=actions(node("strong",line.name+" · 指令保持中"),
      node("span",mes.holds.filter(h=>h.lineId===line.id).map(h=> (line.stations.find(s=>s.id===h.stationId)?.name||h.stationId)+" "+({start:"启动",stop:"停止"}[h.command]||h.command)).join("、")),
      operateButton("撤销保持",()=>act("cancelHold",{line:line.id})));
    strip.classList.add("hold");panel.append(strip);
  }
  const labels = {
    run: "运行",
    stop: "停止",
    alarm: "报警",
    offline: "离线",
    unknown: "待确认",
  };
  for(const line of lines){
    if(monitorLine&&line.id!==monitorLine)continue;
    const observations=snap.mes?.lines?.[line.id];
    const hits=alarms.filter(a=>a.lineId===line.id);
    const a=node("article",null,"line-box"+(hits.length?" has-alarm":""));
    const guide=mes.lines?.[line.id]?.guide;
    const stations = line.stations || [];
    function cmds(station) {
      const live = mes.lines?.[line.id];
      const target = station ? live?.stations?.[station.id] : live;
      const id = station?.id || "";
      const group = actions();
      for (const [command, label] of Object.entries({start:"启动",stop:"停止",reset:"复位"})) {
        const bound=station ? !!station.bindings?.[command] : stations.some(s=>s.bindings?.[command]);
        if (station && !bound) continue;
        const b = operateButton(station ? label : "一键"+label, () => {
          if (command === "stop") return act("command",{line:line.id, station:id, command});
          return confirmCommand(command,line.id,id);
        });
        b.dataset.command = command;
        b.prepend(icon(command));
        b.title = target?.commandHints?.[command] || (!bound
          ? "未绑定「"+label+"」点位，请在产线配置中为参与的工站选择可写变量" : "");
        b.disabled = !canOperate() || !!b.title;
        group.append(b);
      }
      if (station && !group.childElementCount) group.append(node("small","仅监测","muted"));
      return group;
    }
    const status=observations?.state||"unknown";
    const controller=snap.config.devices.find(d=>d.id===line.masterDeviceId);
    const head=actions(node("h2",line.name),node("small",controller?"线主控 "+controller.name+" · "+controller.endpoint:
      stations.length+" 站 · "+stations.filter(s=>snap.devices.some(d=>d.id===s.deviceId&&d.online)).length+" 在线"),
      badge(observations?.badge||labels[status],hits.length?"alarm":status));
    if(hits.length)head.append(styledButton(hits.length+" 条报警",openAlarms,"alarm-trigger"));
    const group=cmds(null);group.className="actions commands";
    head.className="line-header actions";head.append(group);a.append(head);
    if(guide || line.params?.length){
      const dispatch=node("div",null,"dispatch");
      const strip=actions();
      strip.classList.add("line-info");
      if(line.params?.length)strip.append(icon("variables"),node("strong","整线参数下发"));
      if(guide){
        const jump=configButton(guide.message,()=>{
          if(guide.page==="lines")selectedItem.lines=line.id;
          return navigatePage(guide.page,true);
        });
        jump.title=guide.message;
        strip.append(jump);
      }
      dispatch.append(strip);
      if(line.params?.length){
        const params=node("div",null,"line-params");
        for (const p of line.params)params.append(lineParameterRow(line,p));
        dispatch.append(params);
      }
      a.append(dispatch);
    }
    const monitors = stationMonitorPlan(line);
    const kpis = node("div", null, "grid");
    for (const k of monitors.general){
      const metric=node("div",k.name+" · ","card metric");
      metric.append(k.source==="constant"?String(k.constant):monitorValue(k.variableKey,k.deviceId,"span",metric,k)," "+(k.unit||""));
      kpis.append(metric);
    }
    if(kpis.childElementCount)a.append(kpis);
    const grid=node("div",null,"flow-strip");
    grid.dataset.line=line.id;
    grid.classList.toggle("frozen",!!frozenMes);
    const counts={run:0,stop:0,alarm:0,offline:0};
    for(const [index,s] of stations.entries()){
      const view=observations?.stations?.[s.id],status=view?.state||"unknown";
      const device=snap.config.devices.find(d=>d.id===s.deviceId);
      const c=node("div",null,"station");
      c.dataset.state=status;
      const faults=hits.filter(h=>h.stationId===s.id);
      if(status==="run" || status==="stop")counts[status]++;
      if(faults.length || status==="alarm")counts.alarm++;
      if(!snap.devices.some(d=>d.id===s.deviceId && d.online))counts.offline++;
      const name=node("strong",view?.name||s.name||device?.name||"未命名工站");
      name.title=name.textContent;
      const title=actions(node("span",String(index+1).padStart(2,"0"),"mono"),name);
      const stateLabel=view?.mode || (status==="unknown" && s.bindings?.state?"状态未知":
        view && status==="unknown"?"在线":labels[status]);
      title.classList.add("station-title");
      title.append(badge(stateLabel,status));
      const group=cmds(s);group.className="actions commands";
      const header=node("div",null,"station-head");
      header.append(title,stationConnection(device,!!s.deviceId));
      c.append(header);
      const metrics=(monitors.byDevice.get(s.deviceId)||[]).slice(0,stationMonitorLimit);
      const single=metrics[0]?.kpiIndex===-1;
      const hint=faults[0]?.name || (!device?"未绑定设备":status==="offline"?"设备未连接":view?.hint);
      if(!single || hint || faults.length){
        const label=node("span",hint || (metrics.length?"监控项":"—"));
        label.title=label.textContent;
        const summary=actions(label);
        summary.classList.add("station-hint");
        if(faults.length)summary.append(styledButton(faults.length+" 条报警",openAlarms,"alarm-trigger"));
        else if(metrics.length && !single)summary.append(node("span","读数"));
        c.append(summary);
      }
      const readings=node("div",null,"station-readings");
      if(single)readings.classList.add("single-reading");
      for(const k of metrics){
        const point=snap.config.variables.find(v=>v.key===k.variableKey && v.deviceId===s.deviceId);
        const name=k.name||point?.name||"变量已失效";
        const unit=k.unit??point?.unit??"";
        const row=point && point.access!=="WO" ? button("",()=>inspectPoint(s.deviceId,k.variableKey)) : node("div");
        row.append(node("span",stationMonitorLabel(name,device?.name)),monitorValue(k.variableKey,s.deviceId,"strong",row,k,single?hint:""));
        if(unit) row.append(node("small",unit));
        readings.append(row);
      }
      if(readings.childElementCount)c.append(readings);
      c.append(group);
      grid.append(c);
    }
    const heading=flowHeading(grid,stations.length);
    if(stations.length){
      const totals=node("div",null,"flow-totals");
      for(const [key,label] of [["run","运行"],["stop","停机"],["alarm","报警"]]){
        if(key!=="alarm" || counts.alarm)totals.append(node("span",label+" "+counts[key],key));
      }
      totals.append(node("span",(stations.length-counts.offline)+" 在线 · "+counts.offline+" 离线"));
      heading.append(totals);
    }
    a.append(heading,grid);
    if(!stations.length)grid.append(configButton("＋ 添加工站",()=>lineForm(line)));
    const solo = node("div", null, "grid solo-grid"),open=soloVisibility.get(line.id)??allSolosOpen;
    const soloHead=actions();
    const addSolo=configButton("添加离散设备",()=>soloMonitorForm(line,null));
    addSolo.prepend(icon("add"));
    if(line.solos?.length){
      soloHead.append(button((open?"▾ ":"▸ ")+"离散设备 "+line.solos.length,()=>{soloVisibility.set(line.id,!open);render()}),addSolo);
      soloHead.classList.add("solo-heading");a.append(soloHead);
    }else heading.append(addSolo);
    if(open)
    for (const s of line.solos || []) {
      const c = node("div", null, "card");
      const device=snap.config.devices.find(d=>d.id===s.deviceId);
      const head=node("div",null,"solo-title");
      const name=node("h3",s.name||device?.name||"未绑定设备");
      name.title=name.textContent;
      head.append(name);
      if(device){
        const online=snap.devices.some(d=>d.id===s.deviceId&&d.online);
        const stale=observations?.solos?.[s.id]?.stale;
        head.append(!online ? badge("离线","offline") : stale ? badge("未更新","stop") : badge("在线","run"));
      }
      head.append(configButton("编辑",()=>soloMonitorForm(line,s)));
      c.append(head,stationConnection(device,!!s.deviceId));
      if(s.metrics?.length)c.append(soloMetrics(s.deviceId,s.metrics,snap.config.variables));
      else if(["raw-tcp","raw-serial"].includes(device?.protocol))
        c.append(soloChannel(name.textContent,snap.config.variables.find(v=>v.deviceId===s.deviceId && v.access==="RAW")));
      else if(device)c.append(node("div","未配置监控项","solo-empty"));
      solo.append(c);
    }
    if (solo.childElementCount) {
      a.append(solo);
    }
    panel.append(a);
  }

}
function rewriteAddresses(rows) {
  const revision=state.revision, records=state.config.variables.slice();
  const [findLabel,find]=field("查找内容",""),[replaceLabel,replace]=field("替换为","");
  const [modeLabel,mode]=field("匹配方式","plain",[["plain","普通文本"],["regex","正则表达式"]]);
  const preview=node("pre");
  let changes=new Map();
  function update() {
    changes.clear();
    if(!find.value){preview.textContent="请填写查找内容";return}
    try{
      const regex=mode.value==="regex"?new RegExp(find.value,"g"):null,lines=[];
      for(const row of rows){
        if(row.kind==="自由协议" || !row.address)continue;
        const next=regex?row.address.replace(regex,replace.value):row.address.split(find.value).join(replace.value);
        if(next && next!==row.address){changes.set(row.key,next);lines.push(row.name+"  "+row.address+" → "+next)}
      }
      preview.textContent=lines.length?"将修改 "+lines.length+" 条\n"+lines.slice(0,10).join("\n"):"没有匹配地址";
    }catch(e){preview.textContent=e.message;changes.clear()}
  }
  find.oninput=replace.oninput=mode.onchange=update;
  update();
  dialog("批量改地址",[findLabel,replaceLabel,modeLabel,preview],()=>{
    if(!changes.size)throw Error("没有可应用的修改");
    return configureRows("variables",records.map(v=>changes.has(v.key)?{...v,address:changes.get(v.key)}:v),revision);
  },"确认替换");
}
let logFollow=true, logMs=false;
function logPosition(pane){
  if(!pane || (logFollow && !frozenLog))return null;
  // Once the 300-row window fills, the same pixel offset may refer to another message.
  const y=pane.scrollTop;
  for(const row of pane.querySelectorAll(".log-row"))
    if(row.offsetTop+row.offsetHeight>y)
      return {sequence:row.dataset.sequence,offset:row.offsetTop-y};
  return null;
}
function marked(text,term){
  const result=node("span"),value=String(text),folded=value.toLowerCase();
  if(!term){result.textContent=value;return result}
  let from=0,at;
  while((at=folded.indexOf(term,from))>=0){
    result.append(document.createTextNode(value.slice(from,at)),node("mark",value.slice(at,at+term.length)));
    from=at+term.length;
  }
  result.append(document.createTextNode(value.slice(from)));return result;
}
function logPage(position){
  const all=frozenLog||state.logs,term=search.trim().toLowerCase();
  const scoped=all.filter(r=>(!logCategory||r[2]===logCategory)&&(!term||r[3].toLowerCase().includes(term)||r[2].toLowerCase().includes(term)));
  const hits=logLevel?scoped.filter(r=>r[1]===logLevel):scoped;
  const rows=hits.slice(-300);
  const firstSequence=(frozenLog?frozenAt:state.logSequence)-all.length+1;
  let nextIndex=0;
  const matchCount=hits.length;
  const counts=new Map(), levels=new Set(["INF","WRN","ERR","DBG",...all.map(r=>r[1])]);
  for(const r of scoped)counts.set(r[1],(counts.get(r[1])||0)+1);
  const levelButtons=actions();
  for(const key of ["",...levels]){
    const b=button((key||"全部")+" "+(key?counts.get(key)||0:scoped.length),()=>{logLevel=key;render()});
    b.dataset.level=key||"ALL";b.className="log-filter-btn";
    b.setAttribute("aria-current",String(key===logLevel));levelButtons.append(b);
  }
  const [category,pick]=field("分类",logCategory,[["","全部分类"],...Array.from(new Set(all.map(r=>r[2]).filter(Boolean))).sort()]);
  pick.onchange=()=>{logCategory=pick.value;render()};
  const pane=node("div",null,"log-viewport"), lines=node("div",null,"log-lines");
  pane.tabIndex=0;pane.setAttribute("aria-label","日志正文");
  let lastDay="";
  for(const r of rows){
    const stamp=String(r[0]),full=stamp.includes(" "),day=full?stamp.split(" ")[0]:"早期记录（无日期）";
    if(day!==lastDay){lines.append(node("h3",day,"log-day"));lastDay=day}
    const time=full?stamp.slice(stamp.indexOf(" ")+1):stamp;
    const line=node("div",null,"log-row"),level=node("span",r[1],"log-level "+(r[1]==="ERR"?"bad":r[1]==="WRN"?"warn":"muted"));
    const index=all.indexOf(r,nextIndex);
    line.dataset.sequence=String(firstSequence+index);
    nextIndex=index+1;
    line.dataset.level=r[1];line.append(node("time",logMs?time:time.split(".")[0]),level,marked(r[2],term),marked(r[3],term));lines.append(line);
  }
  if(!rows.length)lines.append(node("p",all.length?"暂无记录符合当前筛选":"暂无记录","muted"));
  pane.append(lines);
  const toggle=(name,value,fn)=>{const b=button(name,fn);b.setAttribute("aria-pressed",String(value));return b};
  const freeze=toggle(frozenLog?"恢复刷新":"冻结",!!frozenLog,()=>{
    frozenLog=frozenLog?null:state.logs.slice();frozenAt=state.logSequence;render();
  });
  const copy=button("复制筛选结果",()=>copyLogText(hits.map(r=>r.join("\t")).join("\n")));copy.disabled=!rows.length;
  const downloadAll=button("导出完整缓冲",()=>download("通讯日志-完整.txt",all.map(r=>r.join("\t")).join("\n")));downloadAll.disabled=!all.length;
  const clear=configButton("清空日志",()=>{const revision=state.revision;dialog("清空所有会话的日志缓冲",
    [node("p","当前显示 "+rows.length+" 条，全站缓冲 "+state.logs.length+" 条。磁盘日志保留。")],async()=>{
      await act("clearLogs",{confirmed:true},revision);frozenLog=null;logFollow=true;render();
    },"确认清空")});clear.disabled=!all.length;
  const saveView=button("导出筛选结果",()=>download("通讯日志-筛选.txt",hits.map(r=>r.join("\t")).join("\n")));saveView.disabled=!rows.length;
  levelButtons.classList.add("log-levels");
  el("tools").append(levelButtons,category);
  if(logLevel||logCategory||term)el("tools").append(button("清除筛选",()=>{logLevel="";logCategory="";search="";render()}));
  const follow=toggle("",logFollow,()=>{logFollow=!logFollow;render()});
  follow.disabled=!!frozenLog;
  const status=node("p","","muted");
  function showFollow(){
    follow.textContent=logFollow?"自动滚动":"回到最新";
    follow.setAttribute("aria-pressed",String(logFollow));
    status.textContent="显示 "+rows.length+(matchCount>rows.length?" / 命中 "+matchCount:"")+" · 缓冲 "+all.length+" / 2000 · ";
    if(frozenLog){
      const counter=node("strong",Math.max(0,state.logSequence-frozenAt),"stop");
      counter.id="frozenCount";
      status.append("冻结期间新增 ",counter," 条");
    }else status.append(logFollow?"跟随中":"手动滚动");
  }
  showFollow();
  el("tools").append(toggle("毫秒",logMs,()=>{logMs=!logMs;render()}));
  const audit=configButton("导出操作审计",()=>{
    const day=node("input");day.type="date";day.value=new Date(Date.now()-new Date().getTimezoneOffset()*60000).toISOString().slice(0,10);
    day.setAttribute("aria-label","审计日期");
    dialog("导出操作审计",[node("p","按工作台本机日期，包含账号、来源、变量、上次读值、请求值和结果。"),day],async()=>{
      const result=await api("action",{kind:"auditCsv",day:day.value,revision:state.revision});
      download("操作审计-"+day.value+".csv",result.csv);
    },"导出 CSV");
  });
  panel.append(title("通讯日志",moreActions(copy,saveView,downloadAll,...(canConfigure()?[audit,clear]:[])),follow,freeze),pane,status);
  const anchor=position && lines.querySelector('[data-sequence="'+position.sequence+'"]');
  if(anchor)pane.scrollTop=anchor.offsetTop-position.offset;
  else if(logFollow&&!frozenLog)pane.scrollTop=pane.scrollHeight;
  pane.onscroll=()=>{
    if(!pane.isConnected || !logFollow || frozenLog || pane.scrollTop+pane.clientHeight>=pane.scrollHeight-1)return;
    logFollow=false;showFollow();
  };
}
function filterResults(){
  panel.scrollTop=0;
  panel.querySelector(".table-body")?.scrollTo(0,0);
  render();
}
function render() {
  if (!state) return;
  const editing = document.activeElement?.matches(".line-param-input,.write-cell input") ? document.activeElement : null;
  if (editing?.dataset.composing) {
    if(!editing.dataset.redraw){
      editing.dataset.redraw="1";
      editing.addEventListener("compositionend",()=>setTimeout(render,0),{once:true});
    }
    return;
  }
  const selection = editing ? [editing.selectionStart, editing.selectionEnd, editing.selectionDirection] : null;
  const previousLog=page==="log"?logPosition(panel.querySelector(".log-viewport")):null;
  el("searchLabel").hidden = !(
    ["devices", "variables", "log"].includes(page) && !rawVar
  );
  if(el("search").value!==search)el("search").value=search;
  const scrollables=".table,.route-list,.flow-strip,.table-body,.line-index";
  const samePage=panel.dataset.page===page;
  const panelTop=samePage?panel.scrollTop:0;
  const positions=samePage?[...panel.querySelectorAll(scrollables)].map(n=>[n.scrollLeft,n.scrollTop]):[];
  const toolScroll=samePage?el("pageHead").querySelector(".actions")?.scrollLeft:0;
  variableTooltip.hide();
  variableCells.clear();
  mesCells.length=0;
  flowObserver.disconnect();
  el("tools").replaceChildren();
  panel.replaceChildren();
  panel.dataset.page=page;
  if (page === "devices") devicePage();
  else if (page === "variables") rawVar ? rawPanel() : variablePage();
  else if (page === "mes") mesPage();
  else if (page === "lines" || page === "templates") linePage();
  else if (page==="log") logPage(previousLog);
  else settingsPage();
  updateShell();
  reflectPermissions();
  updateMesOutcome(state.mes?.lastOutcome);
  if(page==="mes")paintMesReadings(frozenMes||state);
  if(toolScroll)el("pageHead").querySelector(".actions").scrollLeft=toolScroll;
  panel.querySelectorAll(scrollables).forEach((n,i)=>{if(positions[i])n.scrollTo(...positions[i])});
  panel.scrollTop=panelTop;
  if(page==="mes" && inspectedPoint){
    for(const strip of panel.querySelectorAll(".flow-strip"))
      strip.scrollLeft=inspectedPoint.flows.get(strip.dataset.line)||0;
    panel.scrollTop=inspectedPoint.top;
  }
  if (editing) {
    const field = document.getElementById(editing.id);
    if (field) {field.focus({preventScroll:true});field.setSelectionRange(...selection)}
  }
}
async function navigatePage(key, record) {
  if (!Object.hasOwn(tabs,key)) key="mes";
  if (rawVar && state?.raw?.active && state.raw.key===rawVar)
    await api("action",{kind:"rawStop",id:rawVar,revision:state.revision});
  rawVar="";
  search="";
  if (D.open) D.close();
  if(record && page!==key){
    const target=new URL(location.href);
    target.searchParams.delete("template");
    target.hash=key;
    history.pushState(null,"",target);
  }
  const previousPage = page;
  showNav(false);
  if(el("alarms").open)el("alarms").close();
  page=key;
  if(previousPage!==key){panel.scrollTop=0;say("")}
  render();
  if(key!=="variables")inspectedPoint=null;
  if (key !== previousPage && !reducedMotion.matches && pageArrival?.playState !== "running") {
    const order = Object.keys(tabs);
    const shift = order.indexOf(key) > order.indexOf(previousPage) ? 10 : -10;
    pageArrival = panel.animate([
      { opacity: 0.82, transform: "translateX(" + shift + "px)" },
      { opacity: 1, transform: "none" },
    ], { duration: 180, easing: "cubic-bezier(.22,.68,.18,1)" });
  }
  syncFeed();
  if(key==="settings" || incomingTemplate){ lastEtag=""; await refresh(true); }
}
window.addEventListener("hashchange",()=>{
  incomingTemplate=new URLSearchParams(location.search).get("template");
  navigatePage(location.hash.slice(1),false).catch(error=>say(error.message));
});
setupShell();
if (el("reconnectNow")) el("reconnectNow").onclick = () => refresh(true);
el("search").oninput = (e) => {
  search = e.target.value;
  if(["devices","variables"].includes(page))filterResults();
  else render();
};
el("cancel").onclick = () => D.close();
el("login").onsubmit = async (e) => {
  e.preventDefault();
  try {
    const r = await api("login", { account:el("account").value.trim(), password: el("password").value });
    useSession(r);
    el("password").value = "";
    say("");
    await refresh();
  } catch (err) {
    say(err.message);
  }
};
el("logout").onclick = async () => {
  try {
    await api("logout", {});
  } finally {
    serial++;
    auth(false);
    say("");
  }
};
(async () => {
  try {
    const r = await api("session");
    useSession(r);
    await refresh();
  } catch {
    auth(false);
  }
  // Wait for the previous snapshot. Keep raw session leases alive on hidden tabs.
  let timer;
  const schedule=()=>{
    clearTimeout(timer);
    syncFeed();
    const fast=!!rawVar || (!liveFeed.active() && (page==="variables" || page==="mes"));
    const delay=!csrf || netLost || document.hidden ? 3000 : fast ? 180 : page==="log" ? 500 : 1000;
    timer=setTimeout(async()=>{try{await refresh(false);}finally{schedule();}},delay);
  };
  document.addEventListener("visibilitychange",()=>{
    if (!document.hidden) refresh(false);
    schedule();
  });
  schedule();
})();
