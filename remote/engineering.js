"use strict";

function uid(prefix) {
  const bits = crypto.getRandomValues(new Uint32Array(2));
  return prefix + "-" + Array.from(bits, (n) => n.toString(36)).join("-");
}
function deviceOptions() {
  const labels = state.config.devices.map(
    (d) =>
      d.name +
      " · " +
      d.protocol +
      " · " +
      d.endpoint +
      (!isRawProtocol(d.protocol) && d.station && d.station !== "—" ? " · 站 " + d.station : ""),
  );
  return state.config.devices.map((d, i) => [
    d.id,
    labels.indexOf(labels[i]) !== labels.lastIndexOf(labels[i])
      ? labels[i] + " · " + d.id
      : labels[i],
  ]);
}
function availableLineDevices(line,record) {
  const used=new Set([...(line.stations||[]),...(line.solos||[])].filter(r=>r!==record && (!record || r.id!==record.id)).map(r=>r.deviceId));
  return deviceOptions().filter(([id])=>!used.has(id) || record?.deviceId===id);
}
function lineEditContext(original){return {live:true,catalog:state.lineCatalog,base:original||null};}
function soloMonitorForm(line,original){
  const revision=state.revision,context=lineEditContext(line),draft=structuredClone(original || {id:uid("solo"),deviceId:"",metrics:[]});
  const form=node("div"), choices=availableLineDevices(line,original);
  const [dl,device]=field("设备管理",draft.deviceId,[["","选择设备"],...choices]);
  const [nl,alias]=field("显示名称",draft.name||"");
  const save=remove=>{
    if(!remove && !device.value)throw Error("请选择设备");
    const record=structuredClone(line);
    record.solos=(record.solos||[]).filter(s=>s.id!==draft.id);
    if(!remove){
      draft.deviceId=device.value;draft.name=alias.value.trim();
      if(draft.metrics.some(m=>!pointOptions(draft.deviceId).some(([key])=>key===m.variableKey)))throw Error("请移除失效变量");
      const i=original?line.solos.findIndex(s=>s.id===draft.id):record.solos.length;
      record.solos.splice(i,0,draft);
    }
    return act("editLine",{...context,record},revision);
  };
  function draw(){
    form.replaceChildren();
    for(const v of state.config.variables.filter(v=>v.deviceId===device.value && v.access!=="WO" && v.kind!=="自由协议")){
      const label=node("label",v.name+" · "+v.address),box=node("input");box.type="checkbox";
      box.checked=draft.metrics.some(m=>m.variableKey===v.key);
      box.onchange=()=>{if(box.checked)draft.metrics.push({variableKey:v.key});else draft.metrics=draft.metrics.filter(m=>m.variableKey!==v.key);draw()};
      label.prepend(box);form.append(label);
    }
    draft.metrics.forEach((m,index)=>{
      const row=node("article"),v=state.config.variables.find(v=>v.deviceId===device.value&&v.key===m.variableKey);
      row.append(node("strong",v?.name||"点位已失效"));
      bindField(row,m,"label","指标名称");bindField(row,m,"unit","单位");
      const up=button("上移",()=>{[draft.metrics[index-1],draft.metrics[index]]=[m,draft.metrics[index-1]];draw()});
      up.disabled=!index;
      row.append(actions(up,button("移除指标",()=>{draft.metrics.splice(index,1);draw()})));form.append(row);
    });
  }
  device.onchange=()=>{draft.metrics=[];draw()};draw();
  const fields=[dl,nl,form];
  if(!choices.length)fields.push(node("p","本线没有可加入的设备，请先到设备管理添加。"));
  if(original)fields.push(button("移除离散设备",()=>{D.close();dialog("解除本线设备卡绑定",[node("p",line.name+" · "+(draft.name||draft.deviceId))],()=>save(true),"确认移除")}));
  dialog(original?"编辑离散设备":"添加离散设备",fields,()=>save(false));
}
function matchesPoint(v,device,write) {
  return v && (!device || device === v.deviceId) && v.kind !== "自由协议" &&
    (write ? v.access !== "RO" : v.access !== "WO");
}
function pointOptions(device, write = false) {
  return [
    ["", "未绑定"],
    ...state.config.variables
      .filter(v=>matchesPoint(v,device,write))
      .map((v) => [
        v.key,
        v.name + " · " + v.address + " · " + v.kind + " · " + v.key,
      ]),
  ];
}
function configureRows(section, records, revision) {
  return act("configure", { section, records }, revision);
}
function bindField(parent, record, key, label, choices, onChange) {
  const [caption, input] = field(label, record[key], choices);
  input.oninput = () => {
    record[key] = input.value;
    if (onChange) onChange(input.value);
  };
  parent.append(caption);
  return input;
}
function stateMapping(parent, mapping) {
  const fields=node("div",null,"state-values");
  ["运行 / 自动对应值", "停止 / 待机对应值", "报警对应值", "手动对应值（可选）", "老化对应值（可选）"].forEach((label, i) =>
    bindField(fields, mapping, i, label),
  );
  parent.append(fields);
}
function ruleFields(parent, rule, device) {
  const group=node("div");
  function drawCondition(){
    group.replaceChildren();
    const kind=state.config.variables.find(v=>v.deviceId===device && v.key===rule.variableKey)?.kind;
    const ops=kind==="Bool"?[["on","接通 ON"],["off","断开 OFF"]]:["String","Hex"].includes(kind)?["==","!="]:
      [...(["Float","Double"].includes(kind)?[]:[["bitSet","第 N 位 = 1"],["bitClear","第 N 位 = 0"]]),"==","!=","<","<=",">",">="];
    if(!ops.some(o=>(Array.isArray(o)?o[0]:o)===rule.op))rule.op=Array.isArray(ops[0])?ops[0][0]:ops[0];
    bindField(group,rule,"op","条件",ops,drawCondition);
    if(!["on","off"].includes(rule.op))bindField(group,rule,"threshold",rule.op.startsWith("bit")?"位号 (0–63)":"阈值");
  }
  bindField(
    parent,
    rule,
    "variableKey",
    "触发点位",
    device ? pointOptions(device) : [["", "未绑定"]],drawCondition,
  );
  bindField(parent, rule, "code", "报警代码");
  bindField(parent, rule, "severity", "等级", [
    ["alarm", "报警"],
    ["warning", "预警"],
  ]);
  drawCondition();parent.append(group);
  bindField(parent, rule, "advice", "处置建议");
}
function lineForm(original,initialSection="stations",focusId="",focusRole="") {
  const revision = state.revision;
  const context=lineEditContext(original);
  const line = structuredClone(
    original || {
      id: uid("line"),
      name: "",
      masterDeviceId: "",
      mapping: ["1", "0", "2"],
      stations: [],
      kpis: [],
      solos: [],
      params: [],
      rules: [],
    },
  );
  const [nl, name] = field("产线名称", line.name);
  const [dl, owner] = field("线主控设备", line.masterDeviceId, [
    ["", "不绑定"],
    ...deviceOptions(),
  ]);
  const master = node("div");
  const drawMaster = () => {
    master.replaceChildren();
    const reporting = (line.stations || []).filter(s=>s.bindings?.state);
    const aggregate = reporting.length ? "由 " + reporting.length + " 个工站汇总" : "不采集";
    if (line.masterDeviceId || line.stateKey) {
      const options = line.masterDeviceId ? pointOptions(line.masterDeviceId) : [];
      options[0] = ["", aggregate];
      if (line.stateKey && !options.some(([id])=>id===line.stateKey))
        options.push([line.stateKey, "失效引用 · " + line.stateKey]);
      bindField(master, line, "stateKey", "整线状态", options, drawMaster);
    } else {
      master.append(node("p","整线状态 · " + aggregate, "muted"));
    }
    if (line.stateKey || reporting.some(s=>s.useLineMapping!==false)) {
      master.append(node("strong","默认状态映射"));
      stateMapping(master, line.mapping);
    }
  };
  const tabs = node("div", null, "actions line-tabs"),
    body = node("div",null,"line-editor");
  let selected = initialSection;
  const sections = {
    stations: "工站",
    kpis: "KPI",
    params: "参数",
    rules: "产线报警",
  };
  const build = () => {
    drawMaster();
    body.replaceChildren();
    body.dataset.section=selected;
    const monitors = stationMonitorPlan(line);
    const points = new Map(state.config.variables.map(p=>[p.key,p]));
    for (const tab of tabs.children)
      tab.setAttribute("aria-current", String(tab.dataset.group === selected));
    const list = line[selected] || (line[selected] = []);
    for (let i = 0; i < list.length; i++) {
      const item = list[i],
        row = node("article");
      const heading=actions(node("b",sections[selected]+" "+String(i+1).padStart(2,"0")));
      heading.classList.add("editor-heading");
      row.append(heading);
      function edit(obj, key, label, opts, change) {
        return bindField(row, obj, key, label, opts, change);
      }
      if(selected!=="stations")edit(item, "name", "名称");
      if (selected === "stations") {
        const [aliasLabel,alias]=field("工站显示名",item.followDeviceName?"":item.name);
        alias.placeholder=state.config.devices.find(d=>d.id===item.deviceId)?.name||"跟随设备管理";
        alias.oninput=()=>{item.followDeviceName=!alias.value.trim();item.name=alias.value.trim()||alias.placeholder};
        row.append(aliasLabel);
        const grip=node("button");grip.type="button";grip.draggable=true;
        grip.append(icon("grip"));
        grip.title="拖动排序";
        grip.setAttribute("aria-label",grip.title);
        grip.ondragstart=e=>{e.dataTransfer.effectAllowed="move";e.dataTransfer.setData("text/plain",item.id)};
        row.ondragover=e=>e.preventDefault();
        row.ondrop=e=>{e.preventDefault();const from=list.findIndex(s=>s.id===e.dataTransfer.getData("text/plain"));if(from>=0 && from!==i){list.splice(i,0,list.splice(from,1)[0]);build()}};
        heading.prepend(grip);
        heading.append(node("strong",state.config.devices.find(d=>d.id===item.deviceId)?.name||"未绑定设备"));
        edit(
          item,
          "deviceId",
          "设备",
          availableLineDevices(line,item),
          () => {
            if(item.followDeviceName)item.name=state.config.devices.find(d=>d.id===item.deviceId)?.name || item.name;
            item.bindings = {};
            item.paramBindings = {};
            item.valueKey = "";
            item.relatedKeys = [];
            for (const rule of item.rules || []) rule.variableKey = "";
            build();
          },
        );
        item.bindings ||= {};
        item.commands ||= {};
        item.paramBindings ||= {};
        const metrics=monitors.byDevice.get(item.deviceId)||[];
        const editor=node("fieldset",null,"station-monitor-editor");
        editor.append(node("legend","卡片监控 "+metrics.length+" / "+stationMonitorLimit));
        const choices=item.deviceId ? pointOptions(item.deviceId).slice(1) : [];
        const available=choices.filter(([key])=>!metrics.some(m=>m.variableKey===key));
        const change=(entry,key)=>{
          changeStationMonitor(line,item,entry,points.get(key),uid("kpi"));
          build();
        };
        for(const [n,m] of metrics.entries()){
          const options=choices.filter(([key])=>key===m.variableKey || !metrics.some(m=>m.variableKey===key));
          if(!options.some(([key])=>key===m.variableKey))options.push([m.variableKey,"失效引用"]);
          const [label,input]=field("监控 "+(n+1),m.variableKey,options);
          input.oninput=()=>change(m,input.value);
          editor.append(actions(label,button("移除监控",()=>change(m,""))));
        }
        if(metrics.length<stationMonitorLimit){
          const [label,input]=field("添加监控变量","",[["",available.length?"选择变量":"无可用变量"],...available]);
          input.disabled=!available.length;
          input.oninput=()=>{if(input.value)change(null,input.value)};
          editor.append(label);
        }
        row.append(editor);
        const rulesGroup = node("fieldset", null, "alarm-rules");
        rulesGroup.append(node("legend", "工站报警规则"), node("p", "触发变量满足设定条件时生成报警。"));
        item.rules ||= [];
        for (const rule of item.rules) {
          const sub = node("article");
          bindField(sub, rule, "name", "工站报警名称");
          ruleFields(sub, rule, item.deviceId);
          sub.append(
            button("移除工站报警", () => {
              item.rules = item.rules.filter((r) => r !== rule);
              build();
            }),
          );
          rulesGroup.append(sub);
        }
        rulesGroup.append(
          button("＋ 新建规则", () => {
            item.rules.push({
              id: uid("rule"),
              name: "新报警",
              op: "==",
              threshold: "1",
              severity: "alarm",
            });
            build();
          }),
        );
        row.append(rulesGroup);
        const roles = {
          state: "状态",
          start: "启动",
          stop: "停止",
          reset: "复位",
        };
        for (const [role, label] of Object.entries(roles)) {
          const options = item.deviceId ? pointOptions(item.deviceId, role !== "state") : [];
          options[0] = ["", "不绑定"];
          const key = item.bindings[role];
          if (key && !options.some(([id]) => id === key))
            options.push([key, "失效引用 · " + key]);
          const block=node("div",null,"binding-editor");
          block.dataset.role=role;
          row.append(block);
          bindField(block,item.bindings,role,label+"点位（可选）",options,build);
          if (!key) continue;
          if (role === "state") {
            const [ml, mode] = field(
              "状态映射",
              item.useLineMapping === false ? "station" : "line",
              [
                ["line", "采用整线设置"],
                ["station", "单独设置"],
              ],
            );
            mode.onchange = () => {
              item.useLineMapping = mode.value === "line";
              build();
            };
            block.append(ml);
            if (item.useLineMapping === false)
              stateMapping(
                block,
                (item.mapping ||= (line.mapping || ["1", "0", "2"]).slice()),
              );
          } else {
            const cmd = item.commands[role] || {
              value: "1",
              mode: "pulse",
              pulseMs: 300,
            };
            item.commands[role] = cmd;
            const settings=node("div",null,"command-settings");
            block.append(settings);
            bindField(settings,cmd, "value", label + "写入值");
            bindField(settings,cmd, "mode", "写入方式", [
              ["hold", "保持"],
              ["pulse", "脉冲"],
            ]);
            const [l, p] = field("脉冲时长 ms", cmd.pulseMs);
            p.type = "number";
            p.min = 1;
            p.max = 60000;
            p.oninput = () => (cmd.pulseMs = Number(p.value));
            settings.append(l);
          }
        }
        for (const p of line.params || [])
          edit(
            item.paramBindings,
            p.id,
            p.name + " 绑定",
            item.deviceId
              ? pointOptions(item.deviceId, true)
              : [["", "未绑定"]],
          );
      } else if (selected === "kpis") {
        const previous={...item};
        edit(
          item,
          "source",
          "来源",
          [
            ["variable", "变量"],
            ["constant", "常量"],
          ],
          () => {
            detachMonitorValue(line,previous);
            if(item.source==="variable" && monitors.byDevice.get(item.deviceId)?.length>=stationMonitorLimit)
              item.deviceId=item.variableKey="";
            build();
          },
        );
        if (item.source === "constant") edit(item, "constant", "常量");
        else
          edit(
            item,
            "variableKey",
            "可读变量",
            pointOptions("").filter(([key])=>{
              const owner=points.get(key)?.deviceId, group=monitors.byDevice.get(owner);
              return !group || owner===item.deviceId || group.length<stationMonitorLimit;
            }),
            key=>{
              detachMonitorValue(line,previous);
              item.deviceId=points.get(key)?.deviceId||"";
              build();
            },
          );
        edit(item, "unit", "单位");
      } else if (selected === "params") {
        edit(item, "unit", "单位");
        const [label, precision] = field("回显小数位", item.precision || 0);
        precision.type = "number";
        precision.min = 0;
        precision.max = 4;
        precision.oninput = () => (item.precision = Number(precision.value));
        row.append(label);
        if (line.masterDeviceId || item.variableKey)
          edit(item,"variableKey","线主控写入点（可选）",line.masterDeviceId
            ? pointOptions(line.masterDeviceId, true) : [["", "不绑定"]]);
      } else {
        ruleFields(row, item, line.masterDeviceId);
      }
      const up = button("上移", () => {
        [list[i], list[i - 1]] = [list[i - 1], list[i]];
        build();
      });
      up.disabled = i === 0;
      const down = button("下移", () => {
        [list[i], list[i + 1]] = [list[i + 1], list[i]];
        build();
      });
      down.disabled = i + 1 === list.length;
      heading.append(
        actions(
          up,
          down,
          button("移除", () => {
            if(selected==="kpis")detachMonitorValue(line,item);
            list.splice(i, 1);
            if(selected==="params")for(const station of line.stations||[])if(station.paramBindings)delete station.paramBindings[item.id];
            build();
          }),
        ),
      );
      row.dataset.item=item.id;
      body.append(row);
    }
    if(selected==="stations"){
      const choices=availableLineDevices(line,null);
      if(!choices.length){body.append(node("p","没有可加入本线的设备。","muted"));return}
      const [dl,d]=field("加入工站的设备","",[["","选择设备"],...choices]);
      const positions=[["end","末尾"],...list.flatMap(s=>[["before:"+s.id,s.name+"之前"],["after:"+s.id,s.name+"之后"]])];
      const [pl,p]=field("插入位置","end",positions);
      body.append(dl,pl,button("加入产线",()=>{
        const device=state.config.devices.find(v=>v.id===d.value);if(!device)return;
        const at=list.findIndex(s=>["before:"+s.id,"after:"+s.id].includes(p.value));
        list.splice(at<0?list.length:at+(p.value.startsWith("after:")?1:0),0,{id:uid("station"),name:device.name,followDeviceName:true,
          deviceId:device.id,bindings:{},commands:{},paramBindings:{},useLineMapping:true,relatedKeys:[],rules:[]});
        build();
      }));
      return;
    }
    body.append(
      button("添加" + sections[selected], () => {
        const item = { id: uid(selected), name: "" };
        if (selected === "kpis")
          Object.assign(item, {
            source: "variable",
            variableKey: "",
            deviceId: "",
            unit: "",
            constant: "",
          });
        if (selected === "params")
          Object.assign(item, { variableKey: "", unit: "", precision: 0 });
        if (selected === "rules")
          Object.assign(item, {
            variableKey: "",
            code: "",
            severity: "alarm",
            op: "==",
            threshold: "1",
            advice: "",
          });
        list.push(item);
        build();
      }),
    );
  };
  for (const [key, label] of Object.entries(sections)) {
    const b = button(label, () => {
      selected = key;
      build();
      body.scrollIntoView({block:"start"});
    });
    b.dataset.group = key;
    tabs.append(b);
  }
  owner.onchange = () => {
    line.masterDeviceId = owner.value;
    line.stateKey = "";
    for (const rule of line.rules || []) rule.variableKey = "";
    for (const p of line.params || []) p.variableKey = "";
    build();
  };
  build();
  dialog(
    original ? "编辑产线" : "新建产线",
    [nl, dl, master, tabs, body],
    () => {
      line.name = name.value.trim();
      line.masterDeviceId = owner.value;
      if (!line.name) throw Error("请输入产线名称");
      const issue=stationMonitorPlan(line).problem;
      if(issue)throw Error(issue);
      selectedItem.lines=line.id;
      return act("editLine",{...context,record:line},revision);
    },
  );
  if(focusId || initialSection!=="stations")requestAnimationFrame(()=>{
    if(!body.isConnected || !D.open)return;
    const target=focusId==="add"?body.lastElementChild:focusId?[...body.children].find(n=>n.dataset.item===focusId):body;
    const point=focusRole && target?.querySelector(`.binding-editor[data-role="${focusRole}"] select`);
    if(point){
      point.focus({preventScroll:true});
      point.scrollIntoView({block:"center"});
    }else target?.scrollIntoView({block:focusId==="add"?"end":"start"});
  });
}
function templateForm(original) {
  const revision = state.revision;
  const tpl = structuredClone(
    original || { id: uid("tpl"), name: "", points: [], includes: [] },
  );
  const [nl, name] = field("模板名称", tpl.name);
  const slots = node("div");
  const parents = node("div");
  parents.append(node("h3", "引用模板"));
  const includes = new Set(tpl.includes || (tpl.baseId ? [tpl.baseId] : []));
  for (const t of state.config.templates.filter((t) => t.id !== tpl.id)) {
    const l = node("label", t.name),
      c = node("input");
    c.type = "checkbox";
    c.checked = includes.has(t.id);
    c.onchange = () => (c.checked ? includes.add(t.id) : includes.delete(t.id));
    l.prepend(c);
    parents.append(l);
  }
  const build = () => {
    slots.replaceChildren();
    for (const [i, p] of tpl.points.entries()) {
      const a = node("article");
      for (const [n, title, opts] of [
        [0, "名称"],
        [
          1,
          "类型",
          [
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
            ...(p[1]==="StringFp"?["StringFp"]:[]),
          ],
        ],
        [2, "字节"],
        [3, "权限", ["可读写", "只读", "只写"]],
        [4, "说明"],
        [5, "地址"],
        [7, "小数位"],
      ]) {
        const [l, v] = field(title, p[n] ?? (n === 7 ? 0 : ""), opts);
        v.oninput = () =>
          (p[n] = n === 2 || n === 7 ? Number(v.value) : v.value);
        a.append(l);
      }
      a.append(
        button("移除点位", () => {
          tpl.points.splice(i, 1);
          build();
        }),
      );
      slots.append(a);
    }
    slots.append(
      button("添加点位", () => {
        tpl.points.push(["", "UInt16", 2, "可读写", "", "", uid("slot"), 0]);
        build();
      }),
    );
  };
  build();
  dialog(original ? "编辑模板" : "新建模板", [nl, parents, slots], () => {
    tpl.name = name.value.trim();
    tpl.includes = Array.from(includes);
    tpl.baseId = tpl.includes[0] || "";
    if (!tpl.name || tpl.points.some((p) => !p[0]?.trim()))
      throw Error("请输入模板及点位名称");
    return configureRows(
      "templates",
      original
        ? state.config.templates.map((t) => (t.id === tpl.id ? tpl : t))
        : state.config.templates.concat(tpl),
      revision,
    );
  });
}
function applyTemplate(tpl,deviceId) {
  const revision = state.revision,
    [l, pick] = field("目标设备", deviceId || state.config.devices[0]?.id, deviceOptions());
  let version = 0,
    preview = null;
  const area = node("div");
  const load = async () => {
    const seq = ++version;
    preview = null;
    area.replaceChildren(node("p", "正在读取点位…"));
    try {
      const data = await api("action", {
        kind: "templatePreview",
        section: "templates",
        revision,
        id: tpl.id,
        device: pick.value,
      });
      if (seq !== version) return;
      preview = data.slots;
      area.replaceChildren();
      if (data.obsolete)
        area.append(
          node("p", "同步后将移除 " + data.obsolete + " 条旧模板变量", "bad"),
        );
      for (const s of preview) {
        const r = node("article"),
          c = node("input"),
          l = node("label", s.name + " · " + s.status + (s.ownerName?" · 来源 "+s.ownerName:""));
        c.type = "checkbox";
        c.checked = s.include;
        c.disabled = s.conflict;
        c.onchange = () => (s.include = c.checked);
        l.prepend(c);
        const [a, v] = field("地址", s.address);
        v.oninput = () => (s.address = v.value);
        r.append(l, a);
        area.append(r);
      }
    } catch (e) {
      if (seq === version) area.replaceChildren(node("p", e.message, "error"));
    }
  };
  dialog(
    "应用模板 · " + tpl.name,
    [l, area],
    () => {
      if (!preview) throw Error("请先选择设备并等待预览");
      return act(
        "templateApply",
        {
          id: tpl.id,
          device: pick.value,
          slots: preview
            .filter((s) => s.include)
            .map((s) => ({ id: s.id, address: s.address })),
        },
        revision,
      );
    },
    "应用",
  );
  pick.onchange = load;
  load();
}
function templateApplyButton(template){
  const issue=state.templateIssues?.[template.id];
  const apply=configButton("应用到设备",()=>applyTemplate(template));
  if(issue){apply.disabled=true;apply.title=issue;return actions(apply,node("small",issue,"bad"));}
  return apply;
}
const selectedItem={lines:"",templates:""};

const stationProtocols={
  "modbus-tcp":"Modbus TCP","modbus-rtu":"Modbus RTU","modbus-ascii":"Modbus ASCII",
  "siemens-s7-1200":"S7-1200","siemens-s7-1500":"S7-1500","panasonic-mewtocol":"MEWTOCOL",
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

function stationPreview(card, station, number, device, points, edit) {
  const name=station.followDeviceName && device ? device.name : station.name || device?.name || "未命名工站";
  const face=configPrimary("",()=>edit(),"station-face");
  const heading=node("span",null,"station-top");
  heading.append(icon("grip"),node("b",String(number).padStart(2,"0"),"mono"),
    node("small",(station.rules||[]).length+" 条规则"),icon("next"));
  face.title="编辑工站 · "+name;
  face.append(heading,node("strong",name),stationConnection(device,!!station.deviceId));
  const bindings=node("span",null,"point-bindings");
  for(const [key,label] of Object.entries({state:"状态",start:"启动",stop:"停止",reset:"复位"})){
    const id=station.bindings?.[key], point=points.get(id);
    const bound=id && device && matchesPoint(point,station.deviceId,key!=="state");
    const cell=configPrimary("",()=>edit(key),!id?"optional":bound?"bound":"invalid");
    cell.dataset.role=key;
    const text=!id?"未绑定":bound?point.address:"已失效";
    cell.append(icon(key),node("span",label),node("b",text,"mono"));
    cell.title=label+"点位 · "+(bound ? point.name+" · "+point.address : id?"点位已失效":"未绑定（可选）");
    cell.setAttribute("aria-label",name+" · "+cell.title+"，选择变量");
    bindings.append(cell);
  }
  card.append(face,bindings);
}

function lineSection(line,key,title,glyph) {
  const section=node("article",null,"line-section "+key);
  const edit=configButton("配置",()=>lineForm(line,key));
  edit.prepend(icon("edit"));
  edit.title="配置"+title;
  const heading=actions(icon(glyph),node("h3",title),node("span",line[key]?.length||0,"count"),edit);
  heading.classList.add("section-heading");
  section.append(heading);
  return section;
}

function lineOverview(line,devices,points) {
  const grid=node("div",null,"line-overview");
  const distribution=node("div",null,"line-options");
  const metrics=lineSection(line,"kpis","产线 KPI","chart");
  const groups=node("div",null,"metric-groups");
  // Never reorder the saved KPI list. A later run for the same device starts a new group.
  let lastOwner,group;
  for(const row of line.kpis||[]) {
    const constant=row.source==="constant";
    const owner=constant?null:row.deviceId||"";
    const device=devices.get(owner),point=points.get(row.variableKey);
    if(!group || owner!==lastOwner){
      group=node("section");
      const heading=node("h4",null,"metric-owner");
      heading.append(icon(constant?"lines":"devices"),node("span",constant?"整线":device?.name||"设备已移除"),
        node("small",constant?"常量":"变量地址"));
      group.append(heading);
      groups.append(group);
      lastOwner=owner;
    }
    const label=stationMonitorLabel(row.name||point?.name,device?.name);
    const valid=constant || (device && point?.deviceId===owner);
    const metric=actions(node("span",label),node("small",row.unit??(constant?"":point?.unit??"")),
      node("span",constant?row.constant:valid?point.address:"点位已失效",valid?"mono":"bad"));
    metric.classList.add("metric-row");
    metric.title=row.name||point?.name||"";
    group.append(metric);
  }
  if(group)metrics.append(groups);
  else metrics.append(node("p","尚未配置监控指标","muted"));
  const params=lineSection(line,"params","整线下发参数","variables");
  for(const row of line.params||[]) {
    const targets=(line.stations||[]).filter(s=>s.paramBindings?.[row.id]).length;
    const scope=[row.variableKey?"线主控":"",targets?targets+" 个工站":""].filter(Boolean).join(" · ");
    const item=actions(node("strong",row.name),node("small",row.unit),node("span",scope||"未绑定"));
    item.classList.add("option-row");
    params.append(item);
  }
  if(!line.params?.length)params.append(node("p","尚未配置下发参数","muted"));
  const rules=lineSection(line,"rules","产线报警规则","alarm");
  for(const row of line.rules||[]) {
    const item=actions(node("span",row.name),node("span",points.get(row.variableKey)?.address,"mono"));
    item.classList.add("option-row");
    rules.append(item);
  }
  if(!line.rules?.length)rules.append(node("p","尚未配置产线报警规则","muted"));
  distribution.append(params,rules);
  grid.append(metrics,distribution);
  return grid;
}

function linePage() {
  const lines=page==="lines",list=state.config[page];
  const create=()=>lines?lineForm(null):templateForm(null);
  const add=lines?"新建产线":"新建模板";
  panel.append(title(tabs[page],...(lines?[button("返回监控",()=>navigatePage("mes",true))]:[]),
    moreActions(...controls()),configPrimary("＋ "+add,create)));
  if(!list.length){
    panel.append(emptyPage(page,lines?"还没有产线":"还没有寄存器模板",lines?"从设备管理选择工站，再绑定变量配置中的点位。":"定义可重复使用的寄存器点位，也可以导入现有模板。",configPrimary("＋ "+add,create),configButton("导入 JSON",()=>importSection(page))));
    return;
  }
  const v=list.find(x=>x.id===selectedItem[page])||list[0];
  const layout=node("div",null,"split"),index=node("div",null,"line-index"),detail=node("div",null,"table-body");
  index.append(node("h3",(lines?"产线列表":"模板列表")+" · "+list.length));
  for(const row of list){
    const b=button("",()=>{selectedItem[page]=row.id;render()});
    b.setAttribute("aria-current",String(row===v));
    b.title=row.name;
    b.append(node("strong",row.name),node("small",lines?(row.stations||[]).length+" 工站 · "+(row.solos||[]).length+" 离散设备":(row.points||[]).length+" 点位 · "+(row.includes||[]).length+" 引用"));
    index.append(b);
  }
  if(list.length===1)layout.classList.add("single-item");
  layout.append(index,detail);panel.append(layout);
  const ops=actions(
          configButton("编辑", () => (lines ? lineForm(v) : templateForm(v))),
          ...(lines ? [configButton("复制产线",async()=>{
            const c=structuredClone(v);c.id=uid("line");c.name+=" 副本";
            for(const st of c.stations||[]){st.id=uid("station");for(const rule of st.rules||[])rule.id=uid("rule")}
            for(const rule of c.rules||[])rule.id=uid("rule");
            selectedItem.lines=c.id;
            await act("editLine",{...lineEditContext(null),record:c});
          })] : [templateApplyButton(v)]),
          configButton("删除", () => {
            const rev = state.revision,context=lines?lineEditContext(v):null;
            dialog(
              "删除" + (lines ? "产线" : "模板"),
              [node("p", lines?v.name:v.name+" · 将移除其他模板对此模板的引用。已生成的设备变量会保留。")],
              () =>
                lines?act("editLine",{...context,record:null},rev):act("removeTemplate",{id:v.id,confirmed:true},rev),
              "确认删除",
            );
          }),
        );
  ops.firstElementChild.prepend(icon("edit"));
  if(lines)ops.children[1].prepend(icon("copy"));
  ops.lastElementChild.prepend(icon("trash"));
  const identity=actions(node("h2",v.name));
  identity.classList.add("detail-name");
  const head=actions(identity,ops);
  head.classList.add("detail-head");detail.append(head);
  if(!lines){
    const count=new Set(state.config.variables.filter(p=>p.templateId===v.id||p.templateName===v.name).map(p=>p.deviceId)).size;
    const refs=(v.includes||[]).map(id=>list.find(t=>t.id===id)?.name||id);
    identity.append(node("small",(v.points||[]).length+" 个点位"),node("small",count+" 台设备使用"),
      node("small",refs.length?"引用 "+refs.join("、"):"无引用"));
    if(state.templateIssues?.[v.id])detail.append(node("p",state.templateIssues[v.id],"bad"));
    const registers=table(["名称","地址","类型","字节","权限","小数位","说明"],
      (v.points||[]).map(p=>[p[0],p[5],p[1],p[2],p[3],p[7]??0,p[4]]));
    registers.classList.add("registers");
    detail.append(registers);
    return;
  }
  const devices=new Map(state.config.devices.map(d=>[d.id,d]));
  const points=new Map(state.config.variables.map(p=>[p.key,p]));
  const stations=v.stations||[];
  const master=devices.get(v.masterDeviceId);
  const rules=v.rules?.length||0;
  const totalRules=stations.reduce((n,s)=>n+(s.rules?.length||0),rules);
  identity.append(node("small",stations.length+" 个工站"),node("small",(v.solos||[]).length+" 台离散设备"),
    node("small",totalRules+" 条报警规则"));
  const topology=node("article",null,"topology");
  const strip=node("div",null,"flow-strip");
  const heading=flowHeading(strip,stations.length+1,"工艺拓扑",stations.length>1?"拖动卡片排序":"");
  const legend=node("div",null,"binding-legend");
  legend.append(node("span","已绑定","bound"),node("span","未绑定（可选）","optional"),node("span","失效","invalid"),node("span","静态预览"));
  heading.append(legend);
  const general=configPrimary("",()=>lineForm(v),"line-general");
  const owner="线主控 "+(master?.name||(v.masterDeviceId?"已失效":"不绑定"));
  general.title="编辑整线属性 · "+v.name+" · "+owner;
  general.append(node("span","整线"),node("strong",v.name),node("span",owner,!master&&v.masterDeviceId?"bad":""),
    node("small",(v.params?.length||0)+" 个可下发参数"),node("small",rules+" 条产线报警规则"),icon("next"));
  const addStation=configPrimary("添加工站",()=>lineForm(v,"stations","add"),"add-station");
  addStation.prepend(icon("add"));
  topology.append(heading,general,strip);
  for(const [i,s] of stations.entries()){
    const dev=devices.get(s.deviceId);
    const b=node("div",null,"station config-station");
    b.draggable=canConfigure();
    b.ondragstart=event=>{event.dataTransfer.effectAllowed="move";event.dataTransfer.setData("application/x-workbench-station",s.id)};
    b.ondragover=event=>{if(event.dataTransfer.types.includes("application/x-workbench-station"))event.preventDefault()};
    b.ondrop=event=>{
      if(!canConfigure())return;
      event.preventDefault();
      const from=stations.findIndex(t=>t.id===event.dataTransfer.getData("application/x-workbench-station"));
      if(from<0||from===i)return;
      const copy=structuredClone(v),revision=state.revision,context=lineEditContext(v);
      copy.stations.splice(i,0,copy.stations.splice(from,1)[0]);
      dialog("保存工站顺序",[node("p",copy.stations.map(t=>t.name).join(" → "))],
        ()=>act("editLine",{...context,record:copy},revision),"保存排序");
    };
    stationPreview(b,s,i+1,dev,points,role=>lineForm(v,"stations",s.id,role));
    strip.append(b);
  }
  strip.append(addStation);
  detail.append(topology,lineOverview(v,devices,points));
}
