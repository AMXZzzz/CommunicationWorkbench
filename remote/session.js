"use strict";

let csrf="", sessionGeneration=0, localSession=false, netLost=false;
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
    sessionGeneration++;
    el("trendDialog")?.close();
    liveFeed.stop();
    csrf = "";
    lastEtag = "";
    setDisconnected(false);
    localSession=false;
    identity={};
    resetWorkspace();
    showNav(false);
    el("alarms").close();
    el("mode").textContent = "";document.title="通讯调试工具";
    if (D.open) D.close();
    el("password").focus();
  }
}

async function api(path, body, resume=true, etag="") {
  const generation=sessionGeneration;
  const opts = { credentials: "same-origin", cache: "no-store", headers: {} };
  if(path==="state" && page==="variables" && variablesView.selected)
    opts.headers["X-Workbench-Point"]=encodeURIComponent(variablesView.selected);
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
  if(generation!==sessionGeneration)throw Error("会话已结束");
  if (res.status === 304) return { notModified: true, etag: res.headers.get("ETag") || etag };
  const reply = await res.json();
  if(generation!==sessionGeneration)throw Error("会话已结束");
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

async function startSession(){
  el("login").onsubmit = async (e) => {
    e.preventDefault();
    try {
      const r = await api("login", { account:el("account").value.trim(), password: el("password").value });
      useSession(r);
      el("password").value = "";
      say("");
      await refresh(true);
    } catch (err) {
      say(err.message);
    }
  };
  el("logout").onclick = async () => {
    try {
      await api("logout", {});
    } finally {
      auth(false);
      say("");
    }
  };
  try {
    const r = await api("session");
    useSession(r);
    await refresh();
  } catch {
    auth(false);
  }
}
