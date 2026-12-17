"use strict";

const glyphs = {
  mes: "M3 4h18v13H3z M6 11h3l2-4 3 7 2-4h2 M12 17v3 M8 20h8",
  lines: "M2 9h6v6H2z M16 3h6v6h-6z M16 15h6v6h-6z M8 12h4V6h4 M12 12v6h4",
  devices: "M3 4h18v6H3z M3 14h18v6H3z M6 7h1 M6 17h1 M15 7h3 M15 17h3",
  variables: "M3 5h10m4 0h4 M3 12h4m4 0h10 M3 19h10m4 0h4 M13 3h4v4h-4z M7 10h4v4H7z M13 17h4v4h-4z",
  templates: "M2 7l10-5 10 5-10 5z M2 12l10 5 10-5 M2 17l10 5 10-5",
  log: "M5 2h9l5 5v15H5z M14 2v6h5 M8 12h8 M8 16h6",
  settings: "M9 5l1-3h4l1 3 3 1 3 5-2 2v2l1 2-3 3-3-1-2 3-3-1-1-2-3-1-2-4 2-3-1-3 3-3z M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0",
  alarm:"M12 3L2 20h20z M12 9v4 M12 16v.3",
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
  el("navToggle").onclick=()=>showNav(el("shade").hidden);
  el("shade").onclick=()=>showNav(false);
  window.matchMedia("(max-width: 820px)").addEventListener("change",()=>showNav(false));
  document.addEventListener("keydown",e=>{
    if(e.key==="Escape" && !el("shade").hidden)showNav(false);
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
    variables:state.config.variables.length,templates:state.config.templates.length,log:state.logs.length,settings:""};
  el("mode").textContent=tabs[page];
  document.title=tabs[page]+" · 通讯调试工具";
  updateConnection();
  el("status").textContent="设备在线 "+online+" / "+total+"　·　变量 "+counts.variables+"　·　轮询 "+state.config.variables.filter(v=>v.poll).length;
  for(const b of document.querySelectorAll("nav [data-page]")){
    const k=b.dataset.page;
    b.setAttribute("aria-current",String(k===page));
    const count=b.querySelector("small,.tab-badge");
    if(count){
      count.textContent=counts[k];
      count.hidden=counts[k]==="";
    }
  }
  const header=panel.querySelector(":scope > .toolbar");
  if(header)el("pageHead").replaceChildren(header);
  el("filters").hidden=el("searchLabel").hidden&&!el("tools").childElementCount;
  el("search").placeholder=({devices:"搜索设备名称 / IP / 串口 / 协议",variables:"搜索变量名称 / 地址",log:"搜索正文 / 分类"})[page]||"";
}
function deviceList(routes){
  const list=node("div",null,"route-list");
  const counts=new Map();
  for(const v of state.config.variables){
    const c=counts.get(v.deviceId)||[0,0];
    c[0]++;if(v.poll)c[1]++;
    counts.set(v.deviceId,c);
  }
  const devices=new Map(state.config.devices.map(d=>[d.id,d]));
  const online=new Set(state.devices.filter(d=>d.online).map(d=>d.id));
  list.append(node("h3","设备 · "+routes.length));
  for(const [id,name] of [["","全部设备"],...routes]){
    const d=devices.get(id), n=counts.get(id)||[0,0];
    const b=button("",()=>{variableRoute=id;render()});
    b.setAttribute("aria-current",String(variableRoute===id));
    if(id)b.append(node("i",null,"dot "+(online.has(id)?"run":"")));
    b.append(node("strong",name),node("small",String(id?n[0]:state.config.variables.length)));
    b.append(node("small",id?(d?d.protocol+" · "+d.endpoint:"设备已移除"):state.config.variables.filter(v=>v.poll).length+" 条轮询"));
    list.append(b);
  }
  return list;
}
