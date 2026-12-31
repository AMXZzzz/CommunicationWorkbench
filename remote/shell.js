"use strict";

const el = (id) => document.getElementById(id);
const D = el("dialog"),
  panel = el("panel");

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

function title(name, ...items) {
  const row = node("div", null, "toolbar");
  row.append(node("h1", name), actions(...items));
  return row;
}

const mobileTabKeys = [["mes","监控"],["variables","变量"],["devices","设备"],["log","日志"],["settings","设置"]];
if (/Huawei|HarmonyOS|Mobile|Android|iPhone/i.test(navigator.userAgent)) {
  document.documentElement.classList.add("is-phone");
}

const glyphs = {
  mes: "M3 4h18v13H3z M6 11h3l2-4 3 7 2-4h2 M12 17v3 M8 20h8",
  state: "M2 12h5l3-8 4 16 3-8h5",
  lines: "M2 9h6v6H2z M16 3h6v6h-6z M16 15h6v6h-6z M8 12h4V6h4 M12 12v6h4",
  devices: "M3 4h18v6H3z M3 14h18v6H3z M6 7h1 M6 17h1 M15 7h3 M15 17h3",
  variables: "M3 5h10m4 0h4 M3 12h4m4 0h10 M3 19h10m4 0h4 M13 3h4v4h-4z M7 10h4v4H7z M13 17h4v4h-4z",
  templates: "M2 7l10-5 10 5-10 5z M2 12l10 5 10-5 M2 17l10 5 10-5",
  log: "M5 2h9l5 5v15H5z M14 2v6h5 M8 12h8 M8 16h6",
  settings: "M9 5l1-3h4l1 3 3 1 3 5-2 2v2l1 2-3 3-3-1-2 3-3-1-1-2-3-1-2-4 2-3-1-3 3-3z M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0",
  alarm:"M12 3L2 20h20z M12 9v4 M12 16v.3",
  chart:"M3 4v16h18 M8 16v-5 M13 16V5 M18 16V9",
  add:"M12 5v14 M5 12h14",
  edit:"M14 5l5 5 M4 15L16 3a2 2 0 0 1 3 0l2 2a2 2 0 0 1 0 3L9 20l-6 1z",
  copy:"M9 8h12v13H9z M15 5V3H3v13h3",
  trash:"M3 6h18 M9 6V3h6v3 M5 6l1 15h12l1-15 M10 10v7 M14 10v7",
  grip:"M9 5v.5 M15 5v.5 M9 12v.5 M15 12v.5 M9 19v.5 M15 19v.5",
  check:"M4 12l5 5L20 6",
  next:"M9 5l7 7-7 7",
  start:"M6 4l13 8-13 8z",
  stop:"M5 5h14v14H5z",
  reset:"M3 4v6h6 M3 10a9 9 0 1 1 2 8",
  listen:"M3 4h18v13H3z M3 8h18 M7 20h10 M12 17v3",
  password:"M5 10h14v11H5z M8 10V7a4 4 0 0 1 8 0v3 M12 14v3",
  proxy:"M3 7h17l-4-4 M21 17H4l4 4",
  tunnel:"M9 15l6-6 M13 6l2-2a4 4 0 0 1 6 6l-4 4a4 4 0 0 1-5 0 M11 18l-2 2a4 4 0 0 1-6-6l4-4a4 4 0 0 1 5 0",
  search:"M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0 M15 15l6 6",
};
function icon(key) {
  const svg=document.createElementNS("http://www.w3.org/2000/svg","svg");
  svg.setAttribute("viewBox","0 0 24 24");
  svg.setAttribute("aria-hidden","true");
  const p=document.createElementNS(svg.namespaceURI,"path");
  p.setAttribute("d",glyphs[key]);
  svg.append(p);
  return svg;
}
function styledButton(text,fn,cls="primary") {
  const b=button(text,fn);
  b.className=cls;
  return b;
}
function badge(text,tone="") {
  return node("span",text,"badge "+tone);
}
function emptyPage(key,heading,hint,...items) {
  const box=node("div",null,"empty-view");
  const mark=node("div",null,"empty-mark");
  mark.append(icon(key));
  box.append(mark,node("h2",heading),node("p",hint,"muted"),actions(...items));
  return box;
}
function switcher(options,selected,change) {
  const bar=node("div",null,"segments");
  for(const [value,label] of options){
    const b=button(label,()=>change(value));
    b.setAttribute("aria-pressed",String(value===selected));
    bar.append(b);
  }
  return bar;
}
function showNav(open) {
  el("shade").hidden=!open;
  el("navToggle").setAttribute("aria-expanded",String(open));
  el("tabs").classList.toggle("open",open);
  el("content").inert=open;
}
function setupShell(){
  el("login").querySelector("h1").prepend(icon("password"));
  el("navToggle").onclick=()=>showNav(el("shade").hidden);
  el("shade").onclick=()=>showNav(false);
  window.matchMedia("(max-width: 820px)").addEventListener("change",()=>showNav(false));
  document.addEventListener("keydown",e=>{
    if(e.key==="Escape" && !el("shade").hidden){showNav(false);return}
    if(e.isComposing || !state || !el("shade").hidden || D.open || el("alarms").open || el("searchLabel").hidden)return;
    const searchBox=el("search");
    if((e.ctrlKey||e.metaKey) && !e.altKey && !e.shiftKey && e.key.toLowerCase()==="f"){
      e.preventDefault();
      searchBox.focus();
      searchBox.select();
    }else if(e.key==="Escape" && e.target===searchBox){
      e.preventDefault();
      if(searchBox.value){searchBox.value="";searchBox.dispatchEvent(new Event("input"))}
      else searchBox.blur();
    }
  });
  el("searchLabel").prepend(icon("search"));
  el("fullscreen").onclick=async()=>{
    try{
      if(document.fullscreenElement)await document.exitFullscreen();
      else await document.documentElement.requestFullscreen();
    }catch{say("当前浏览器不支持全屏，请使用浏览器的全屏菜单。")}
  };
  document.addEventListener("fullscreenchange",()=>{
    el("fullscreen").textContent=document.fullscreenElement?"退出全屏":"全屏";
  });
  for(const [k,name] of Object.entries(tabs)){
    const b=button("",()=>navigatePage(k,true));
    b.dataset.page=k;
    b.append(icon(k),node("span",name),node("small"));
    el("tabs").append(b);
  }
  for(const [k,name] of mobileTabKeys){
    const b=button(name,()=>navigatePage(k,true));
    b.dataset.page=k;
    b.prepend(icon(k));
    if(k==="mes")b.append(node("span","","tab-badge"));
    el("mobileTabs").append(b);
  }
}
function updateConnection(){
  el("host").textContent=netLost?"服务中断":"服务已连接";
  el("host").classList.toggle("bad",netLost);
}
function updateShell(){
  const online=state.devices.filter(d=>d.online).length;
  const total=state.config.devices.length;
  const alarms=state.mes?.activeAlarms?.length||0;
  const counts={mes:alarms||"",devices:online+"/"+total,lines:state.config.lines.length,
    variables:state.config.variables.length,templates:state.config.templates.length,log:state.logs.length||"",settings:""};
  el("mode").textContent=tabs[page];
  document.title=tabs[page]+" · 通讯调试工具";
  updateConnection();
  el("status").textContent="设备在线 "+online+" / "+total+"　·　变量 "+counts.variables+"　·　轮询 "+state.config.variables.filter(v=>v.poll).length;
  for(const b of document.querySelectorAll("#tabs [data-page], #mobileTabs [data-page]")){
    const k=b.dataset.page;
    if(k===page)b.setAttribute("aria-current","true");
    else b.removeAttribute("aria-current");
    const count=b.querySelector("small,.tab-badge");
    if(count){
      count.textContent=counts[k];
      count.hidden=counts[k]==="";
    }
  }
  const header=panel.querySelector(":scope > .toolbar");
  if(header)el("pageHead").replaceChildren(header);
  el("filters").hidden=el("searchLabel").hidden&&!el("tools").childElementCount;
  el("filters").dataset.page=page;
  el("search").placeholder=({devices:"搜索设备名称 / IP / 串口 / 协议",variables:"变量名 / 地址 / 设备",log:"搜索正文 / 分类"})[page]||"";
  el("pageHint").textContent=!el("searchLabel").hidden?"Ctrl + F 搜索　·　Esc 清空关键词":
    page==="mes" && panel.querySelector(".station-readings button")?"点击工站读数查看对应变量":"";
}

const stationProtocols={
  "modbus-tcp":"Modbus TCP","modbus-rtu":"Modbus RTU","modbus-ascii":"Modbus ASCII",
  "siemens-s7-1200":"S7-1200","siemens-s7-1500":"S7-1500","panasonic-mewtocol":"MEWTOCOL",
  "mitsubishi-mc":"三菱 MC 3E","omron-fins":"欧姆龙 FINS/TCP","opc-ua":"OPC UA",
  "raw-tcp":"Raw TCP","raw-serial":"Raw Serial"
};
function stationConnection(device,missing=false) {
  const detail=node("span",null,"station-link");
  if(device) {
    let endpoint=(device.endpoint||"").trim();
    if(device.transport?.toLowerCase()==="serial" || /^COM\d+\b/i.test(endpoint)){
      endpoint=endpoint.split("·")[0].trim();
      if(device.station!=null && device.protocol!=="raw-serial")endpoint+=" · 站 "+device.station;
    }
    detail.title=[device.name,device.protocol,device.endpoint].filter(Boolean).join(" · ");
    detail.dataset.protocol=device.protocol||"";
    detail.append(icon("devices"),node("span",stationProtocols[device.protocol]||device.protocol,"mono"),node("span",endpoint,"mono"));
  } else {
    detail.append(node("span",missing?"设备已移除":"未绑定设备",missing?"bad":"muted"));
  }
  return detail;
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
