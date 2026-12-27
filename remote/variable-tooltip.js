"use strict";

// One floating view, sourced only from the displayed readings (including frozen ones).
const variableTooltip = (() => {
  const sources=new WeakMap();
  const bubble=document.createElement("div");
  bubble.id="variableTooltip";
  bubble.setAttribute("role","tooltip");
  bubble.hidden=true;
  document.body.append(bubble);
  let anchor=null, timer;

  function content({point,heading,value,error,diagnostic}){
    const block=node("div",null,"variable-tip-body");
    block.append(node("strong",heading||point.name),
      node("small",[point.address,point.kind,point.access].filter(Boolean).join(" · "),"mono"),
      node("div",value,error?"tip-value mono alarm":"tip-value mono"));
    if(diagnostic)block.append(node("div",diagnostic,"tip-diagnostic"));
    if(point.note?.trim()){
      const note=node("div",null,"tip-note");
      note.append(node("span",point.note));
      block.append(note);
    }
    return block;
  }
  function hide(){
    clearTimeout(timer);
    anchor?.removeAttribute("aria-describedby");
    anchor=null;
    bubble.hidden=true;
    bubble.replaceChildren();
  }
  function refresh(){
    if(!anchor?.isConnected || document.querySelector("dialog[open]"))return hide();
    const info=sources.get(anchor)();
    bubble.replaceChildren(content(info));
    if(info.action)bubble.append(node("small",info.action,"tip-action"));
    bubble.hidden=false;
    const rect=anchor.getBoundingClientRect(), {width,height}=bubble.getBoundingClientRect();
    const x=rect.left+(rect.width-width)/2;
    const y=rect.top>=height+16 ? rect.top-height-8 : rect.bottom+8;
    bubble.style.left=Math.max(8,Math.min(x,innerWidth-width-8))+"px";
    bubble.style.top=Math.max(8,Math.min(y,innerHeight-height-8))+"px";
    anchor.setAttribute("aria-describedby",bubble.id);
  }
  function show(target){
    if(anchor===target)return;
    hide();
    anchor=target;
    timer=setTimeout(refresh,380);
  }
  function bind(target,getInfo){
    sources.set(target,getInfo);
    target.onpointerenter=e=>{if(e.pointerType!=="touch")show(target)};
    target.onpointerleave=target.onblur=()=>{if(anchor===target)hide()};
    target.onfocus=()=>{if(target.matches(":focus-visible"))show(target)};
  }
  document.addEventListener("keydown",e=>{if(e.key==="Escape")hide()});
  document.addEventListener("pointerdown",hide,true);
  document.addEventListener("scroll",hide,true);
  window.addEventListener("resize",hide);
  return {bind,hide,update(){if(!bubble.hidden)refresh()},details(target,extra=null){
    const info=sources.get(target)();
    hide();
    const fields=[content(info)];
    if(extra)fields.push(extra);
    if(canTrend(info.point))fields.push(button("趋势与历史",()=>{D.close();openTrend(info.point);}));
    dialog("变量详情",fields,null);
  }};
})();
