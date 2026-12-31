"use strict";

const variablesView = (() => {
  let variableRoute="", variableView="";
  let inspectedPoint=null, selectedVariable="";
  const writes=new Map(), variableCells=new Map();

  function intervalText(key) {
    const p=state.cadence;
    return p?.key===key && p.count?p.mean+" / "+p.max+" ms":"等待连续采样";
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

  function update(previous){
    if(rawView.key || !same(previous.receipts,state.receipts))return false;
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
    if(v.kind==="自由协议")return configButton("收发",()=>rawView.open(v));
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

  function showDevice(id){
    variableRoute=id;
    variableView="";
    return navigatePage("variables",true);
  }

  async function inspectPoint(deviceId,key) {
    if (!state.config.variables.some(v=>v.deviceId===deviceId && v.key===key && v.access!=="WO")) {
      say("监控项已变更，请检查产线配置");
      return;
    }
    inspectedPoint={deviceId,key,top:panel.scrollTop,flows:new Map(
      [...panel.querySelectorAll(".flow-strip")].map(strip=>[strip.dataset.line,strip.scrollLeft]))};
    selectedVariable=key;
    await showDevice(deviceId);
    panel.querySelector(".inspected-variable")?.scrollIntoView({block:"center",inline:"nearest"});
  }

  function restoreMonitorPosition(){
    if(!inspectedPoint)return;
    for(const strip of panel.querySelectorAll(".flow-strip"))
      strip.scrollLeft=inspectedPoint.flows.get(strip.dataset.line)||0;
    panel.scrollTop=inspectedPoint.top;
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

  function reset(){
    variableRoute=variableView=selectedVariable="";
    inspectedPoint=null;
    writes.clear();
    variableCells.clear();
  }

  return {
    render:variablePage, update, reset, showDevice, inspectPoint, restoreMonitorPosition,
    get route(){return variableRoute},
    get selected(){return selectedVariable},
    clearInspection(){inspectedPoint=null},
    unmount(){variableCells.clear()}
  };
})();
