"use strict";
let themeSection;
function buildThemeSection() {
  const root = document.documentElement;
  const section = node("article");
  const choices = node("div",null,"theme-choices");
  const slider = node("input"), lock = node("input"), output = node("output");
  slider.type = "range";
  slider.setAttribute("aria-label","背景透明度");
  lock.type = "checkbox";
  const night = node("label","锁定深色");
  night.prepend(lock);
  const tools = actions(node("span","背景透明度"),slider,output,
    button("恢复默认",()=>setWallpaperOptions(null,lock.checked)),night);
  tools.classList.add("theme-tools");
  slider.oninput = lock.onchange = () => setWallpaperOptions(slider.value,lock.checked);
  const groups = switcher(workbenchThemeGroups.map(g=>[g.id,g.name]),"",showGroup);
  function showGroup(id) {
    if (choices.dataset.group === id) return;
    choices.dataset.group = id;
    tools.hidden = id !== "background";
    choices.replaceChildren();
    for (const [index,group] of workbenchThemeGroups.entries()) {
      groups.children[index].setAttribute("aria-pressed",String(id===group.id));
      if (id !== group.id) continue;
      for (const palette of group.choices) {
        const b = button("",()=>{
          const picker = el("themePicker");
          picker.value = palette.id;
          picker.dispatchEvent(new Event("change"));
        });
        b.dataset.themeId = palette.id;
        b.setAttribute("aria-pressed",String(root.dataset.theme===palette.id));
        const preview = node(palette.wallpaper?"img":"span",null,"theme-preview");
        if (palette.wallpaper) {
          preview.alt = "";
          preview.loading = "lazy";
          preview.style.objectFit = "cover";
          preview.src = palette.wallpaper;
        } else {
          preview.style.background = "linear-gradient(90deg,"+palette.sidebar+" 21%,"+palette.base+" 21%)";
          for (const color of [palette.okInk,palette.amber,palette.red]) {
            const card = node("i");
            Object.assign(card.style,{color,background:palette.surface,borderColor:palette.line});
            preview.append(card);
          }
        }
        b.append(preview,node("strong",palette.name),node("small",palette.description));
        choices.append(b);
      }
    }
  }
  let lastTheme;
  function sync() {
    const id = root.dataset.theme;
    if (lastTheme !== id) {
      lastTheme = id;
      showGroup(workbenchPalette(id).wallpaper?"background":"solid");
      for (const b of choices.children) b.setAttribute("aria-pressed",String(b.dataset.themeId===id));
    }
    slider.value = root.dataset.transparency;
    output.textContent = slider.value+"%";
    lock.checked = root.hasAttribute("data-night");
  }
  section.className="theme-settings";
  section.append(actions(node("h2","界面外观"),groups,node("small","仅保存到当前浏览器")),tools,choices);
  document.addEventListener("appearancechange",sync);
  sync();
  return section;
}
function settingsPage() {
  panel.append(title("系统设置"));
  const access = state.access;
  if (!access) {
    panel.append(node("p", identity.role && identity.role!=="管理员" ? "访问设置仅限管理员查看。当前账号 · "+identity.actor+" · "+identity.role : "正在读取现场设置…"));
    return;
  }
  const engine = node("article", null, "engine-overview");
  const facts = node("dl");
  const online = state.devices.filter(d=>d.online).length;
  for(const [label,value] of [["工程","现场工程"],["设备",online+" / "+state.devices.length+" 在线"],
    ["引擎","Qt "+access.qtVersion],["可用协议",state.protocols]]){
    const item=node("div");
    const entry=node("dd");
    if(Array.isArray(value)){
      entry.className="protocol-list";
      for(const protocol of value)entry.append(node("span",protocol));
    }else entry.textContent=value;
    item.append(node("dt",label),entry);
    facts.append(item);
  }
  const routes = button("查看设备", () =>
    document.querySelector('#tabs [data-page="devices"]').click(),
  );
  engine.append(actions(icon("devices"),node("h2","通讯引擎"),routes),facts);
  panel.append(engine);
  const cards = node("div", null, "grid");
  for (const [key, label, status, detail] of [
    [
      "listen",
      "浏览器服务",
      access.status,
      [access.bind + ":" + access.port, ...access.addresses].join(" · "),
    ],
    [
      "password",
      "访问口令",
      access.hasPassword ? "远程口令已设置" : "未设置远程口令",
      localSession ? "本机免登录。请在电脑端管理远程访问。" : "修改口令后，远程浏览器需要重新登录。",
    ],
    [
      "proxy",
      "反向代理",
      access.proxyEnabled ? "已启用" : "已关闭",
      access.https ? "强制 HTTPS" : "子路径 " + (access.prefix || "/"),
    ],
    [
      "tunnel",
      "内网穿透",
      access.tunnelStatus,
      access.frpcInstalled ? "frpc 客户端已安装" : "程序目录缺少 frpc.exe",
    ],
  ]) {
    const card = node("article");
    const heading = actions(icon(key),node("h2",label));
    card.append(heading,node("strong",status||"—"),node("p",detail,"muted"));
    if(!localSession)card.append(button("配置" + label, () => settingsDialog(key, access)));
    cards.append(card);
  }
  themeSection ??= buildThemeSection();
  panel.append(cards,themeSection);
}
function settingsDialog(section, current) {
  const fields = [],
    inputs = {},
    checks = {},
    options = Object.assign({}, current);
  const titles = {
    listen: "浏览器服务",
    password: "访问口令",
    proxy: "反向代理",
    tunnel: "内网穿透",
  };
  function input(key, name, value, type = "text") {
    const [label, control] = field(name, value);
    control.type = type;
    control.name = key;
    if (type === "password") control.autocomplete = "new-password";
    fields.push(label);
    inputs[key] = control;
    return control;
  }
  function checkbox(key, label, checked) {
    const cap = node("label", label),
      control = node("input");
    control.type = "checkbox";
    control.name = key;
    control.checked = checked;
    cap.prepend(control);
    fields.push(cap);
    checks[key] = control;
    return control;
  }
  if (section === "listen") {
    checkbox("enabled", "启用浏览器服务", options.enabled);
    input("bind", "监听 IP", options.bind);
    input("port", "监听端口", options.port, "number");
    fields.push(
      node(
        "p",
        "修改地址或端口后请从新入口登录。关闭服务后可在现场 Qt 工作台重新开启。",
        "muted",
      ),
    );
  } else if (section === "password") {
    input("password", "新访问口令", "", "password").minLength = 4;
    input("confirm", "再次输入口令", "", "password");
  } else if (section === "proxy") {
    const active = checkbox(
      "proxyEnabled",
      "启用反向代理",
      options.proxyEnabled,
    );
    input("prefix", "子路径前缀", options.prefix);
    input("proxy", "可信代理 IP（逗号分隔）", options.proxy);
    const tls = checkbox("https", "强制 HTTPS", options.https);
    input("publicOrigin", "外部 HTTPS 入口", options.publicOrigin);
    const update = () => {
      tls.disabled = !active.checked;
      if (!active.checked) tls.checked = false;
      inputs.publicOrigin.disabled = !tls.checked;
    };
    active.onchange = update;
    tls.onchange = update;
    update();
    fields.push(
      node(
        "p",
        "强制 HTTPS 后仅接受来自可信代理的 HTTPS 请求，浏览器将记录 30 天 HSTS。",
        "muted",
      ),
    );
  } else {
    checkbox("tunnel", "启用 frpc 客户端", options.tunnel);
    input("server", "frps 主机", options.server);
    input("serverPort", "frps 端口", options.serverPort, "number");
    input("remotePort", "映射端口", options.remotePort, "number");
    input("token", "frps Token", "", "password").placeholder = options.hasToken
      ? "已设置，留空保留"
      : "按 frps 配置填写";
    if (options.hasToken) checkbox("clearToken", "清除已保存的 Token", false);
    fields.push(
      node(
        "p",
        options.frpcInstalled
          ? "客户端状态 · " + options.tunnelStatus
          : "开启前请将 frpc.exe 放在工作台程序目录。",
        "muted",
      ),
    );
  }
  dialog(
    "配置" + titles[section],
    fields,
    async () => {
      const values = {};
      for (const [k, v] of Object.entries(inputs))
        values[k] = v.type === "number" ? Number(v.value) : v.value;
      for (const [k, v] of Object.entries(checks)) values[k] = v.checked;
      if (section === "password") {
        if (!values.password || values.password !== values.confirm)
          throw Error("请确保两次输入的口令相同");
        delete values.confirm;
      }
      if (section === "tunnel") {
        if (!values.clearToken && !values.token) delete values.token;
        if (values.clearToken) values.token = "";
        delete values.clearToken;
      }
      const res = await api("settings", {
        section,
        values,
        revision: current.revision,
      });
      if (!res.relogin) {
        state.access = res.settings;
        say("设置已保存");
        return;
      }
      serial++;
      auth(false);
      if (!res.settings.enabled) {
        say("浏览器服务已停止，可在现场 Qt 工作台重新开启。");
        return;
      }
      const a = res.settings,
        old = new URL(location.href);
      const direct =
        old.protocol === "http:" && Number(old.port || 80) === current.port;
      const target =
        a.https && a.publicOrigin
          ? new URL(a.publicOrigin)
          : new URL(old.origin);
      if (direct && !a.https) {
        target.port = String(a.port);
        if (a.bind !== current.bind && !["0.0.0.0", "::"].includes(a.bind))
          target.hostname = a.bind.includes(":") ? "[" + a.bind + "]" : a.bind;
      }
      target.pathname = (a.prefix || "") + "/";
      target.hash = "settings";
      say("设置已保存，请重新登录。 ");
      const link = node("a", "打开工作台");
      link.href = target.href;
      el("notice").append(link);
    },
    "保存设置",
  );
}
