"use strict";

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
    : "mes";
let search="";
let incomingTemplate = new URLSearchParams(location.search).get("template");

const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)");
let pageArrival = null;
reducedMotion.addEventListener("change", () => {
  if (reducedMotion.matches) pageArrival?.cancel();
});

// A view returns true from update() if it patched the current DOM in place.
// Rebuilding a page releases DOM references. Session reset also clears drafts.
const views = {
  devices: devicesView,
  variables: variablesView,
  mes: mesView,
  log: logsView,
  lines: {render:linePage, update:()=>true, reset:resetEngineeringSelection},
  templates: {render:linePage, update:()=>true},
  settings: {render:settingsPage, update:previous=>previous.access && same(previous.access,state.access)}
};

function activeView(){
  return page==="variables" && rawView.key ? rawView : views[page];
}

function refreshLivePage(previous){
  if(!["lines","templates","log"].includes(page) && !same(previous.devices,state.devices))return false;
  return activeView().update?.(previous) ?? false;
}

function unmountPage(){
  variableTooltip.hide();
  flowObserver.disconnect();
  views[panel.dataset.page]?.unmount?.();
  el("tools").replaceChildren();
  panel.replaceChildren();
}

function resetWorkspace(){
  state=null;
  search="";
  say("");
  unmountPage();
  rawView.reset();
  for(const view of Object.values(views))view.reset?.();
  el("search").value="";
  el("pageHead").replaceChildren();
}

function applyIncomingTemplate(){
  if (page === "variables" && incomingTemplate) {
    const template = state.config.templates.find(t => t.id === incomingTemplate);
    incomingTemplate = "";
    if (template) applyTemplate(template);
    else say("链接中的模板已移除");
  }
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
  const view=activeView();
  const position=view.position?.();
  el("searchLabel").hidden = !(
    ["devices", "variables", "log"].includes(page) && !rawView.key
  );
  if(el("search").value!==search)el("search").value=search;
  const scrollables=".table,.route-list,.flow-strip,.table-body,.line-index";
  const samePage=panel.dataset.page===page;
  const panelTop=samePage?panel.scrollTop:0;
  const positions=samePage?[...panel.querySelectorAll(scrollables)].map(n=>[n.scrollLeft,n.scrollTop]):[];
  const toolScroll=samePage?el("pageHead").querySelector(".actions")?.scrollLeft:0;
  unmountPage();
  panel.dataset.page=page;
  view.render(position);
  updateShell();
  reflectPermissions();
  mesView.outcome(state.mes?.lastOutcome);
  view.paint?.();
  if(toolScroll)el("pageHead").querySelector(".actions").scrollLeft=toolScroll;
  panel.querySelectorAll(scrollables).forEach((n,i)=>{if(positions[i])n.scrollTo(...positions[i])});
  panel.scrollTop=panelTop;
  if(page==="mes")variablesView.restoreMonitorPosition();
  if (editing) {
    const field = document.getElementById(editing.id);
    if (field) {field.focus({preventScroll:true});field.setSelectionRange(...selection)}
  }
}

async function navigatePage(key, record) {
  if (!Object.hasOwn(tabs,key)) key="mes";
  if(rawView.key)await rawView.leave();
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
  if(key!=="variables")variablesView.clearInspection();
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

startSession().then(startRefreshLoop);
