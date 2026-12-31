"use strict";

const mesView = (() => {
  const mesParamDrafts = new Map(), mesParamSends = new Map();
  let frozenMes=null, allSolosOpen=true;
  const soloVisibility=new Map();
  const mesCells=[];
  let monitorLine="";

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

  // Settle sent values even while the operator is viewing another page.
  function settleReceipts(){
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
    return waiting!==mesParamSends.size;
  }

  function update(previous){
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
      const row=point && point.access!=="WO" ? button("",()=>variablesView.inspectPoint(deviceId,point.key)) : node("div");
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
        const pending={value};
        mesParamSends.set(key,pending);syncButton();
        try {
          const response = await api("action", {kind:"parameter", line:line.id, id:param.id, value, confirmed, revision});
          if(mesParamSends.get(key)!==pending)return;
          pending.ticket=response.ticket;
          say(response.message,response.ticket);
        } catch (error) {
          if(mesParamSends.get(key)!==pending)return;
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
      if(monitorLine)selectConfigLine(monitorLine);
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
            if(guide.page==="lines")selectConfigLine(line.id);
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
          const row=point && point.access!=="WO" ? button("",()=>variablesView.inspectPoint(s.deviceId,k.variableKey)) : node("div");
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

  function reset(){
    frozenMes=null;
    monitorLine="";
    allSolosOpen=true;
    soloVisibility.clear();
    mesParamDrafts.clear();
    mesParamSends.clear();
    mesCells.length=0;
    updateMesOutcome(null);
  }

  return {
    render:mesPage, update, reset, settleReceipts,
    paint(){paintMesReadings(frozenMes||state)},
    outcome:updateMesOutcome,
    unmount(){mesCells.length=0}
  };
})();
