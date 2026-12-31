"use strict";

const logsView = (() => {
  let logLevel="", logCategory="", frozenLog=null, frozenAt=0;
  let logFollow=true, logMs=false;

  async function copyLogText(text){
    if(!text){say("当前筛选没有日志");return}
    try{
      if(navigator.clipboard?.writeText){await navigator.clipboard.writeText(text);say("已复制筛选结果");return}
    }catch{}
    const draft=node("textarea");draft.value=text;
    document.body.append(draft);draft.select();
    const copied=document.execCommand("copy");draft.remove();
    if(copied){say("已复制筛选结果");return}
    draft.readOnly=true;dialog("复制筛选结果",[draft],()=>{},"完成");draft.select();
  }

  function update(previous){
    if(frozenLog){
      const since=Math.max(0,state.logSequence-frozenAt);
      const counter=el("frozenCount");
      if(counter && counter.textContent!==String(since))counter.textContent=since;
      return true;
    }
    return state.logs===previous.logs && state.logSequence===previous.logSequence;
  }

  function logPosition(pane){
    if(!pane || (logFollow && !frozenLog))return null;
    // Once the 300-row window fills, the same pixel offset may refer to another message.
    const y=pane.scrollTop;
    for(const row of pane.querySelectorAll(".log-row"))
      if(row.offsetTop+row.offsetHeight>y)
        return {sequence:row.dataset.sequence,offset:row.offsetTop-y};
    return null;
  }
  function marked(text,term){
    const result=node("span"),value=String(text),folded=value.toLowerCase();
    if(!term){result.textContent=value;return result}
    let from=0,at;
    while((at=folded.indexOf(term,from))>=0){
      result.append(document.createTextNode(value.slice(from,at)),node("mark",value.slice(at,at+term.length)));
      from=at+term.length;
    }
    result.append(document.createTextNode(value.slice(from)));return result;
  }
  function logPage(position){
    const all=frozenLog||state.logs,term=search.trim().toLowerCase();
    const scoped=all.filter(r=>(!logCategory||r[2]===logCategory)&&(!term||r[3].toLowerCase().includes(term)||r[2].toLowerCase().includes(term)));
    const hits=logLevel?scoped.filter(r=>r[1]===logLevel):scoped;
    const rows=hits.slice(-300);
    const firstSequence=(frozenLog?frozenAt:state.logSequence)-all.length+1;
    let nextIndex=0;
    const matchCount=hits.length;
    const counts=new Map(), levels=new Set(["INF","WRN","ERR","DBG",...all.map(r=>r[1])]);
    for(const r of scoped)counts.set(r[1],(counts.get(r[1])||0)+1);
    const levelButtons=actions();
    for(const key of ["",...levels]){
      const b=button((key||"全部")+" "+(key?counts.get(key)||0:scoped.length),()=>{logLevel=key;render()});
      b.dataset.level=key||"ALL";b.className="log-filter-btn";
      b.setAttribute("aria-current",String(key===logLevel));levelButtons.append(b);
    }
    const [category,pick]=field("分类",logCategory,[["","全部分类"],...Array.from(new Set(all.map(r=>r[2]).filter(Boolean))).sort()]);
    pick.onchange=()=>{logCategory=pick.value;render()};
    const pane=node("div",null,"log-viewport"), lines=node("div",null,"log-lines");
    pane.tabIndex=0;pane.setAttribute("aria-label","日志正文");
    let lastDay="";
    for(const r of rows){
      const stamp=String(r[0]),full=stamp.includes(" "),day=full?stamp.split(" ")[0]:"早期记录（无日期）";
      if(day!==lastDay){lines.append(node("h3",day,"log-day"));lastDay=day}
      const time=full?stamp.slice(stamp.indexOf(" ")+1):stamp;
      const line=node("div",null,"log-row"),level=node("span",r[1],"log-level "+(r[1]==="ERR"?"bad":r[1]==="WRN"?"warn":"muted"));
      const index=all.indexOf(r,nextIndex);
      line.dataset.sequence=String(firstSequence+index);
      nextIndex=index+1;
      line.dataset.level=r[1];line.append(node("time",logMs?time:time.split(".")[0]),level,marked(r[2],term),marked(r[3],term));lines.append(line);
    }
    if(!rows.length)lines.append(node("p",all.length?"暂无记录符合当前筛选":"暂无记录","muted"));
    pane.append(lines);
    const toggle=(name,value,fn)=>{const b=button(name,fn);b.setAttribute("aria-pressed",String(value));return b};
    const freeze=toggle(frozenLog?"恢复刷新":"冻结",!!frozenLog,()=>{
      frozenLog=frozenLog?null:state.logs.slice();frozenAt=state.logSequence;render();
    });
    const copy=button("复制筛选结果",()=>copyLogText(hits.map(r=>r.join("\t")).join("\n")));copy.disabled=!rows.length;
    const downloadAll=button("导出完整缓冲",()=>download("通讯日志-完整.txt",all.map(r=>r.join("\t")).join("\n")));downloadAll.disabled=!all.length;
    const clear=configButton("清空日志",()=>{const revision=state.revision;dialog("清空所有会话的日志缓冲",
      [node("p","当前显示 "+rows.length+" 条，全站缓冲 "+state.logs.length+" 条。磁盘日志保留。")],async()=>{
        await act("clearLogs",{confirmed:true},revision);frozenLog=null;logFollow=true;render();
      },"确认清空")});clear.disabled=!all.length;
    const saveView=button("导出筛选结果",()=>download("通讯日志-筛选.txt",hits.map(r=>r.join("\t")).join("\n")));saveView.disabled=!rows.length;
    levelButtons.classList.add("log-levels");
    el("tools").append(levelButtons,category);
    if(logLevel||logCategory||term)el("tools").append(button("清除筛选",()=>{logLevel="";logCategory="";search="";render()}));
    const follow=toggle("",logFollow,()=>{logFollow=!logFollow;render()});
    follow.disabled=!!frozenLog;
    const status=node("p","","muted");
    function showFollow(){
      follow.textContent=logFollow?"自动滚动":"回到最新";
      follow.setAttribute("aria-pressed",String(logFollow));
      status.textContent="显示 "+rows.length+(matchCount>rows.length?" / 命中 "+matchCount:"")+" · 缓冲 "+all.length+" / 2000 · ";
      if(frozenLog){
        const counter=node("strong",Math.max(0,state.logSequence-frozenAt),"stop");
        counter.id="frozenCount";
        status.append("冻结期间新增 ",counter," 条");
      }else status.append(logFollow?"跟随中":"手动滚动");
    }
    showFollow();
    el("tools").append(toggle("毫秒",logMs,()=>{logMs=!logMs;render()}));
    const audit=configButton("导出操作审计",()=>{
      const day=node("input");day.type="date";day.value=new Date(Date.now()-new Date().getTimezoneOffset()*60000).toISOString().slice(0,10);
      day.setAttribute("aria-label","审计日期");
      dialog("导出操作审计",[node("p","按工作台本机日期，包含账号、来源、变量、上次读值、请求值和结果。"),day],async()=>{
        const result=await api("action",{kind:"auditCsv",day:day.value,revision:state.revision});
        download("操作审计-"+day.value+".csv",result.csv);
      },"导出 CSV");
    });
    panel.append(title("通讯日志",moreActions(copy,saveView,downloadAll,...(canConfigure()?[audit,clear]:[])),follow,freeze),pane,status);
    const anchor=position && lines.querySelector('[data-sequence="'+position.sequence+'"]');
    if(anchor)pane.scrollTop=anchor.offsetTop-position.offset;
    else if(logFollow&&!frozenLog)pane.scrollTop=pane.scrollHeight;
    pane.onscroll=()=>{
      if(!pane.isConnected || !logFollow || frozenLog || pane.scrollTop+pane.clientHeight>=pane.scrollHeight-1)return;
      logFollow=false;showFollow();
    };
  }

  function reset(){
    logLevel=logCategory="";
    frozenLog=null;
    frozenAt=0;
    logFollow=true;
    logMs=false;
  }
  return {render:logPage, update, reset, position:()=>logPosition(panel.querySelector(".log-viewport"))};
})();
