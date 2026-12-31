"use strict";

const devicesView = (() => {
  let deviceStatus="";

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

  function updateDetail(next){
    const linkDetail=D.open && D.querySelector("[data-link-detail]");
    if(linkDetail && (next.diagnostics || next.devices || next.config))renderTrafficDetail(linkDetail);
  }

  function update(previous){
    if(previous.diagnostics!==state.diagnostics)
      for(const line of document.querySelectorAll("[data-link-stats]")) renderTraffic(line);
    return true;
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
    const goVars=id=>variablesView.showDevice(id);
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
        if(profile.opcUa)detail("会话","匿名 · 无加密");
        else if(profile.direct)detail("传输方式","TCP 客户端");
        else if(profile.slot>=0)detail("机架 / 槽位",(d.rack??0)+" / "+(d.slot??profile.slot));
        else detail("站号",d.station??"—");
        if(!profile.opcUa)detail("字节序",d.order||profile.order||"—");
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

  return {render:devicePage, update, updateDetail, reset(){deviceStatus=""}};
})();
