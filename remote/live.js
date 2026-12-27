"use strict";

// An authenticated, read-only SSE channel. Reconnects never replay user actions.
// A blocked or buffering proxy leaves the HTTP snapshot loop in fast mode.
function createReadingStream(apply){
  let request=null,session="",retryAt=0,received=0;
  const active=()=>!!request && received>0 && performance.now()-received<7000;
  function stop(){
    request?.abort();
    request=null; session=""; received=0;
  }
  function sync(key){
    if(key!==session)stop();
    if(!key || request || Date.now()<retryAt || !window.ReadableStream || !window.AbortController)return;
    session=key;
    const controller=request=new AbortController();
    async function consume(){
      const res=await fetch("api/events",{credentials:"same-origin",cache:"no-store",signal:controller.signal,
        headers:{"X-Workbench-CSRF":key,Accept:"text/event-stream"}});
      if(!res.ok || !res.body || !res.headers.get("Content-Type")?.includes("text/event-stream"))
        throw Error("实时通道不可用");
      const reader=res.body.getReader(),decoder=new TextDecoder();
      let buffer="";
      while(request===controller){
        const {value,done}=await reader.read();
        if(done || request!==controller)break;
        buffer+=decoder.decode(value,{stream:true});
        let i;
        while((i=buffer.indexOf("\n\n"))!==-1){
          const event=buffer.slice(0,i);
          buffer=buffer.slice(i+2);
          received=performance.now();
          if(event.startsWith("data: "))apply(JSON.parse(event.slice(6)));
        }
        if(buffer.length>1024*1024)throw Error("实时帧过大");
      }
    }
    consume().catch(()=>{if(request===controller)retryAt=Date.now()+5000}).finally(()=>{
      if(request!==controller)return;
      const reconnect=received>0;
      stop();
      if(reconnect)sync(key);
      else retryAt=Date.now()+5000;
    });
  }
  return {sync,active,stop};
}
