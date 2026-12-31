"use strict";

// One snapshot and one refresh loop for every page. Views never start polling.
let state=null, pendingRefresh=null, lastEtag="";
const same=(a,b)=>a===b || JSON.stringify(a)===JSON.stringify(b);

function mergeReadings(rows,patch) {
  const changes=new Map(patch.map(row=>[row.key,row]));
  return changes.size ? rows.map(row=>changes.get(row.key)||row) : rows;
}
function olderReadings(version,current){
  const [p,r]=String(version).split("-").map(Number);
  const [point,reading]=String(current).split("-").map(Number);
  return p<point || p===point && r<reading;
}

const liveFeed=createReadingStream(frame=>{
  if(!csrf || !state?.cursor || document.hidden || rawView.key || !["mes","variables"].includes(page))return;
  const cursor=state.cursor.split(".");
  if(frame.version && frame.revision===state.revision &&
     (cursor[3]===frame.version || olderReadings(frame.version,cursor[3])))return;
  if(frame.refresh || frame.revision!==state.revision || (frame.readingPatch && frame.prior!==cursor[3])){
    refresh(false);
    return;
  }
  if(CSS.supports("selector(select:open)") && document.querySelector("#content select:open"))return;
  const previous=state;
  cursor[3]=frame.version;
  state={...state,cursor:cursor.join("."),readings:frame.readings||mergeReadings(state.readings,frame.readingPatch)};
  if(frame.mes && state.mes)state.mes={...state.mes,...frame.mes};
  if(!refreshLivePage(previous))render();
});
function syncFeed(){
  liveFeed.sync(!netLost && !document.hidden && !rawView.key && (page==="mes" || page==="variables") ? csrf : "");
}
async function refresh(force=false) {
  // Periodic polls can skip a tick. A save must wait for a fresh snapshot before closing the editor.
  if (!force && pendingRefresh) return;
  while (pendingRefresh) await pendingRefresh;
  if (!csrf) return;
  if (!force && CSS.supports("selector(select:open)") && document.querySelector("#content select:open")) return;
  pendingRefresh = readSnapshot(force);
  try {
    await pendingRefresh;
  } finally {
    pendingRefresh = null;
  }
}

async function readSnapshot(force) {
  const seq = sessionGeneration;
  try {
    const query = rawView.key ? "?raw=" + encodeURIComponent(rawView.key) : page==="settings" ? "?settings=1" : "";
    const next = await api("state" + query, undefined, true, force ? "" : lastEtag);
    if (seq !== sessionGeneration || !csrf) return;
    setDisconnected(false);
    if (next && next.notModified) return;
    lastEtag = next.__etag || "";
    delete next.__etag;
    // The server only sends sections changed since this client's last applied snapshot.
    const previous = state;
    // A slow HTTP snapshot may finish behind a newer pushed reading.
    if(next.cursor && previous?.cursor && previous.revision===next.revision){
      const incoming=next.cursor.split("."),current=previous.cursor.split(".");
      if(incoming[0]===current[0] && olderReadings(incoming[3],current[3])){
        incoming[3]=current[3];
        next.cursor=incoming.join(".");
        delete next.readingPatch;
        next.readings=previous.readings;
        if(next.mes && previous.mes)Object.assign(next.mes,{lines:previous.mes.lines,overview:previous.mes.overview});
      }
    }
    if(next.readingPatch && next.partial && previous){
      next.readings=mergeReadings(previous.readings,next.readingPatch);
      delete next.readingPatch;
    }
    state = next.partial ? { ...state, ...next } : next;
    devicesView.updateDetail(next);
    // Retire only our own acceptance notice once the final receipt is available.
    if(noticeTicket && state.receipts?.some(r=>r.ticket===noticeTicket && r.status!=="等待应答"))say("");
    const receiptChanged=mesView.settleReceipts();
    auth(true);
    // A reading tick must not replace the user's input, text selection or an open picker.
    if (!force && !receiptChanged && previous && previous.revision===state.revision && refreshLivePage(previous)) {
      updateShell();
      return;
    }
    render();
    applyIncomingTemplate();
  } catch (e) {
    if(seq!==sessionGeneration)return;
    if (e instanceof TypeError || /Failed to fetch|NetworkError/i.test(String(e.message))) {
      setDisconnected(true, "网络或宿主不可达");
    } else {
      say(e.message);
    }
  }
}

async function act(kind, args = {}, revision = state.revision) {
  const r = await api("action", { ...args, kind, revision });
  say(r.message,kind==="command"?r.ticket:0);
  lastEtag = "";
  await refresh(true);
  return r;
}

function startRefreshLoop(){
  // Wait for the previous snapshot. Keep raw session leases alive on hidden tabs.
  let timer;
  const schedule=()=>{
    clearTimeout(timer);
    syncFeed();
    const fast=!!rawView.key || (!liveFeed.active() && (page==="variables" || page==="mes"));
    const delay=!csrf || netLost || document.hidden ? 3000 : fast ? 180 : page==="log" ? 500 : 1000;
    timer=setTimeout(async()=>{try{await refresh(false);}finally{schedule();}},delay);
  };
  document.addEventListener("visibilitychange",()=>{
    if (!document.hidden) refresh(false);
    schedule();
  });
  schedule();
}
