"use strict";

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
// Keep the receipt outside the scrolling panel. Polling may rebuild the panel
// repeatedly without reopening a dismissed receipt or restarting its timer.
const updateMesOutcome = (() => {
  const bar=document.getElementById("mesOutcome");
  let identity, signature, timer, dismissed=false, minimized=false, detailBody=null;
  function collapseLater(){
    clearTimeout(timer);
    if(bar.hidden || minimized || bar.dataset.tone!=="success" ||
       bar.matches(":hover,:focus-within") || document.querySelector("dialog[open]"))return;
    timer=setTimeout(()=>{
      minimized=true;
      bar.classList.add("minimized");
    },6000);
  }
  bar.onpointerenter=bar.onfocusin=()=>clearTimeout(timer);
  bar.onpointerleave=bar.onfocusout=collapseLater;
  document.getElementById("dialog").addEventListener("close",()=>{
    detailBody=null;
    collapseLater();
  });
  return outcome=>{
    const key=outcome?.title ? JSON.stringify([outcome.generation,outcome.serial??outcome.title]) : null;
    const fresh=identity!==key;
    if(fresh){
      identity=key;
      detailBody=null;
      minimized=dismissed=false;
      signature=null;
      bar.classList.remove("minimized");
      clearTimeout(timer);
    }
    const hidden=page!=="mes" || !key || dismissed;
    const wasHidden=bar.hidden;
    bar.hidden=hidden;
    if(hidden){
      clearTimeout(timer);
      if(!key)bar.replaceChildren();
      return;
    }
    const next=JSON.stringify(outcome);
    if(signature===next){
      if(wasHidden)collapseLater();
      return;
    }
    signature=next;
    const {total,success,complete=total,cancelled,replaced}=outcome;
    const failed=!!outcome.postError || complete>success, pending=outcome.checking || complete<total;
    const tone=cancelled?"cancelled":failed?"failed":pending?"pending":"success";
    const count=cancelled?"已取消":replaced?(failed?"扩展执行失败":"扩展已执行"):
      outcome.postError?"后续操作失败":outcome.checking?"扩展核对中":
      pending?"下发中 "+complete+" / "+total:failed?(success?"部分失败 "+success+" / "+total:"下发失败"):
      "已确认 "+success+" / "+total;
    const caption=outcome.caption||outcome.title;
    const summary=node("span",[outcome.firstError,caption].filter(Boolean).join(" · "));
    summary.title=summary.textContent;
    const result=node("strong",count);
    result.prepend(icon(tone==="success"?"check":tone==="pending"?"state":"alarm"));
    const fillDetails=()=>detailBody.replaceChildren(node("h3",caption),node("p",count),
      ...(outcome.details||[]).map(info=>node("p",info)));
    if(detailBody?.isConnected)fillDetails();
    const details=button("明细",()=>{
      detailBody=node("div");
      fillDetails();
      dialog("操作回执",[detailBody],null);
    });
    const close=button("×",()=>{
      dismissed=true;
      bar.hidden=true;
      clearTimeout(timer);
    });
    close.setAttribute("aria-label","关闭操作回执");
    const restore=button("",()=>{
      minimized=false;
      bar.classList.remove("minimized");
      if(restore.matches(":focus-visible"))details.focus();
      collapseLater();
    });
    restore.className="restore";
    restore.append(icon("check"));
    restore.title="展开操作回执 · "+count+" · "+caption;
    restore.setAttribute("aria-label",restore.title);
    if(tone!=="success")minimized=false;
    bar.classList.toggle("minimized",minimized);
    bar.dataset.tone=tone;
    bar.replaceChildren(result,summary,details,close,restore);
    collapseLater();
  };
})();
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
    const b=button("",()=>{variableRoute=id;filterResults()});
    b.setAttribute("aria-current",String(variableRoute===id));
    if(id)b.append(node("i",null,"dot "+(online.has(id)?"run":"")));
    b.append(node("strong",name),node("small",String(id?n[0]:state.config.variables.length)));
    const detail=id?(d?d.protocol+" · "+d.endpoint:"设备已移除"):state.config.variables.filter(v=>v.poll).length+" 条轮询";
    const caption=node("small",d?d.protocol:detail);
    if(d)caption.append(node("span",d.endpoint,"mono"));
    b.append(caption);
    b.title=name+" · "+detail;
    list.append(b);
  }
  return list;
}
