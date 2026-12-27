// This view reads persisted variable samples only. No field reads are issued.
function canTrend(v){
  return v && v.access!=="WO" && !["String","Hex","StringFp","自由协议"].includes(v.kind);
}
function openTrend(point){
  const dialog=el("trendDialog");
  if(dialog.open)return;
  const keys=[point.key];
  let span=600,until=0,data=null,cursors=[],busy=false,version=0,refreshTimer,closed=false;
  const heading=actions(node("h2","变量趋势"),button("关闭",()=>dialog.close()));
  const tools=actions(),legend=actions(),chart=node("canvas"),info=node("div",null,"trend-info");
  const events=node("div",null,"trend-events"),status=node("div",null,"muted");
  const select=node("select");
  select.setAttribute("aria-label","添加对比变量");
  const options=state.config.variables.filter(canTrend);
  const devices=new Map(state.config.devices.map(d=>[d.id,d.name]));
  const periods=[[600,"10 分钟"],[3600,"1 小时"],[86400,"24 小时"]];
  const choose=seconds=>{span=seconds;until=0;reset();};
  const previous=button("上一段",()=>{until=(until||Date.now())-span*1000;reset();});
  const resume=button("实时",()=>{until=0;reset();});
  const exportBtn=button("导出 CSV",()=>load(true));
  exportBtn.className="primary";
  const timeButtons=periods.map(([value,text])=>button(text,()=>choose(value)));
  tools.append(...timeButtons,previous,resume,exportBtn);
  function updateSelection(){
    previous.disabled=(until||Date.now())-span*1000<=Date.now()-86400000;
    timeButtons.forEach((b,i)=>b.setAttribute("aria-pressed",String(span===periods[i][0])));
    resume.setAttribute("aria-pressed",String(!until));
    select.replaceChildren(new Option("＋ 对比变量 · "+keys.length+"/4",""));
    for(const v of options)if(!keys.includes(v.key))select.append(new Option((devices.get(v.deviceId)||"")+" · "+v.name+" · "+v.address,v.key));
    select.disabled=keys.length===4||select.options.length===1;
    legend.replaceChildren(select);
    for(const k of keys.slice(1)){
      const v=options.find(v=>v.key===k);
      legend.append(button(v.name+" ×",()=>{keys.splice(keys.indexOf(k),1);reset();}));
    }
    chart.style.height=Math.max(238,keys.length*140+30)+"px";
  }
  select.onchange=()=>{if(select.value && keys.length<4){keys.push(select.value);reset();}};
  function paint(){
    if(closed)return;
    const w=chart.clientWidth,h=chart.clientHeight,dpr=window.devicePixelRatio||1;
    if(!w || !h)return;
    chart.width=w*dpr;chart.height=h*dpr;
    const ctx=chart.getContext("2d");ctx.scale(dpr,dpr);
    const style=getComputedStyle(dialog);
    const get=(k,fallback)=>style.getPropertyValue("--"+k).trim()||fallback;
    plotTrend(ctx,w,h,data,cursors,{ink:get("ink","#dce6f4"),muted:get("muted","#93a3b6"),grid:get("line","#41526b"),
      colors:[get("accentInk","#58c6fc"),get("ok","#27b994"),"#bd84e9","#ed9960"],alarm:get("red","#ec5865"),write:get("amber","#e3aa54")});
    info.textContent=trendCursors(data,cursors);
    events.textContent=trendEvents(data);
  }
  function reset(){
    ++version;cursors=[];data=null;updateSelection();paint();load(false);
  }
  const wait=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  async function load(csv){
    clearTimeout(refreshTimer);
    if(busy || (!csv && document.hidden)){
      if(!csv)refreshTimer=setTimeout(()=>load(false),500);
      return;
    }
    busy=true;exportBtn.disabled=true;
    const rev=version,parts=[];
    try{
      if(csv || !data)status.textContent=csv?"正在生成 CSV…":"正在读取历史…";
      const request=await api("action",{kind:"trendQuery",keys,span,until:csv&&data?data.until:until,csv});
      let reply;
      do{
        if(closed || version!==rev){
          if(csrf)await api("action",{kind:"trendResult",ticket:request.ticket,discard:true});
          return;
        }
        reply=await api("action",{kind:"trendResult",ticket:request.ticket});
        if(reply.pending)await wait(120);
        else if(reply.chunk)parts.push(Uint8Array.from(atob(reply.chunk),c=>c.charCodeAt(0)));
      }while(reply.pending||reply.more);
      if(closed || version!==rev)return;
      if(csv){
        const link=node("a");link.href=URL.createObjectURL(new Blob(parts,{type:"text/csv;charset=utf-8"}));
        link.download="变量趋势-"+reply.until+".csv";link.click();setTimeout(()=>URL.revokeObjectURL(link.href),3000);
        status.textContent="已导出 "+reply.count+" 条记录";
      }else{
        data=reply;
        status.textContent=(until?"已暂停":"实时")+" · "+new Date(data.from).toLocaleString()+" — "+new Date(data.until).toLocaleString()+" · "+data.count+" 条";
        paint();
      }
    }catch(error){status.textContent=error.message;}
    finally{
      busy=false;exportBtn.disabled=false;
      if(!closed && (!until || (version!==rev && !data))){
        clearTimeout(refreshTimer);refreshTimer=setTimeout(()=>load(false),version!==rev?20:span===600?1000:span===3600?4000:15000);
      }
    }
  }
  chart.onclick=e=>{
    if(!data)return;
    if(!until){until=data.until;clearTimeout(refreshTimer);++version;resume.setAttribute("aria-pressed","false");status.textContent=status.textContent.replace("实时","已暂停");}
    const t=trendStamp(data,e.offsetX,chart.clientWidth);
    cursors=cursors.length===2?[t]:[...cursors,t];paint();
  };
  chart.setAttribute("aria-label","历史趋势，按时间从左至右，点击选择 A、B 游标");
  dialog.replaceChildren(heading,tools,legend,chart,info,status,events);
  dialog.showModal();
  const observer=new ResizeObserver(paint);
  observer.observe(chart);
  dialog.onclose=()=>{closed=true;observer.disconnect();clearTimeout(refreshTimer);dialog.replaceChildren();};
  reset();
}
