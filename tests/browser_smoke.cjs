// Optional UI regression. Run node tests/browser_smoke.cjs [deployed exe] [--rmw] [--remote] with
// Playwright on NODE_PATH. Set CHROME_PATH to use an installed browser.
const assert = require("node:assert/strict");
const {spawn} = require("node:child_process");
const {pbkdf2Sync,randomBytes} = require("node:crypto");
const fs = require("node:fs");
const net = require("node:net");
const path = require("node:path");
const {chromium} = require("playwright");
const streaming = process.argv.includes("--stream");
const rmw = process.argv.includes("--rmw");
const remote = process.argv.includes("--remote");

// Bind the two test PLCs before starting the workbench so no write can reach an existing service.
async function mockPlc() {
  const plc = {word:0x11, writes:[]};
  const connections=new Set();
  const server = net.createServer(socket=>{
    connections.add(socket);
    socket.once("close",()=>connections.delete(socket));
    let data=Buffer.alloc(0);
    socket.on("data",chunk=>{
      data=Buffer.concat([data,chunk]);
      while(data.length>=7 && data.length>=6+data.readUInt16BE(4)){
        const len=6+data.readUInt16BE(4),frame=data.subarray(0,len);
        data=data.subarray(len);
        const pdu=frame.subarray(7);
        if(pdu[0]===3){
          const reply=Buffer.from([0,5,frame[6],3,2,plc.word>>8,plc.word&255]);
          socket.write(Buffer.concat([frame.subarray(0,4),reply]));
          continue;
        }
        if(pdu[0]===6)plc.word=pdu.readUInt16BE(3);
        if(pdu[0]===22){
          const and=pdu.readUInt16BE(3),or=pdu.readUInt16BE(5);
          plc.word=(plc.word & and) | (or & ~and);
        }
        plc.writes.push([pdu.toString("hex"),plc.word]);
        // Another task in the PLC sets bit 7 before the timed pulse clear.
        if((pdu[0]===22 || (pdu[0]===6 && pdu.readUInt16BE(1)===0)) && plc.writes.length===1)plc.word|=0x80;
        socket.write(frame);
      }
    });
  });
  await new Promise(resolve=>server.listen(0,"127.0.0.1",resolve));
  return {set word(value){plc.word=value},writes:plc.writes,endpoint:"127.0.0.1:"+server.address().port,close(){
    server.close();
    for(const socket of connections)socket.destroy();
  }};
}

function project(plcs) {
  return {
    format:"CommunicationWorkbench", version:1,
    devices:["a","b"].map((id,index)=>({
      ...(rmw && index===1 ? {bitWriteMode:"rmw"} : {}),
      id, name:"回环设备 "+id, endpoint:plcs[index].endpoint, station:"1",
      protocol:"modbus-tcp", transport:"tcp", order:"ABCD", autoConnect:false
    })),
    variables:[
      {key:"n", name:"产量", address:"400031", deviceId:"a", kind:"UInt16", access:"RW", poll:false, period:500},
      {key:"bit", name:"启动位", address:"400001.3", deviceId:"b", kind:"Bool", access:"RW", poll:false, period:500}
    ],
    templates:[{id:"t", name:"测试模板", points:[["状态","UInt16",2,"只读","","40003","st",0]]}],
    lines:[{
      id:"l", name:"测试线", mapping:["1","0","2"], solos:[], rules:[],
      params:[{id:"target",name:"目标产量",unit:"件"}],
      kpis:[{id:"count",name:"产量",source:"variable",variableKey:"n",deviceId:"a",unit:"件"}],
      stations:["a","b"].map(deviceId=>({id:"s"+deviceId,name:"工站 "+deviceId,deviceId,
        valueKey:deviceId==="a"?"n":"",bindings:{},rules:[]}))
    }]
  };
}

async function check(page,plcs) {
  const errors = [];
  page.on("pageerror", e=>errors.push(e.message));
  const go = async id => {
    await page.locator('#tabs [data-page="'+id+'"]').click();
    await page.locator('#panel[data-page="'+id+'"]').waitFor();
    await page.locator("#panel").evaluate(panel=>Promise.allSettled(panel.getAnimations().map(a=>a.finished)));
    assert.equal(await page.evaluate(()=>document.body.scrollWidth<=innerWidth),true,id);
  };
  await page.locator(".station .commands").first().waitFor();
  assert.equal(await page.locator("#logout").isVisible(),remote);
  if(!remote){
    const renewed=page.waitForResponse(r=>r.url().endsWith("/api/session") && r.status()===200);
    await page.context().clearCookies();
    await renewed;
    await page.locator(".station .commands").first().waitFor();
    assert.equal(await page.locator("#login").isVisible(),false);
  }
  assert.equal(await page.locator(".station-readings>button").count(),1);
  assert.equal(await page.locator(".station").first().locator(".station-readings span").textContent(),"产量");
  assert.doesNotMatch(await page.locator(".line-box").first().innerText(),/确认停机|未观测|配置参数/);
  await page.locator(".station-readings>button").first().click();
  await page.locator("#panel[data-page=variables]").waitFor();
  assert.equal(await page.locator(".inspected-variable").textContent(),"产量");
  assert.match(await page.locator("tr:has(.inspected-variable)").innerText(),/400031/);
  await page.locator("#search").fill("不匹配");
  await page.getByRole("button",{name:"清除筛选"}).click();
  assert.equal(await page.locator("#search").inputValue(),"");
  await page.getByRole("button",{name:"返回 MES 监控"}).click();
  await page.locator("#panel[data-page=mes]").waitFor();
  assert.deepEqual(plcs.map(p=>p.writes.length),[0,0]);
  assert.equal(await page.locator(".line-box .metric").count(),0);
  assert.equal(await page.locator(".station .commands").filter({hasText:"仅监测"}).count(),2);
  const lineCommands = page.locator(".line-header .commands button");
  assert.deepEqual(await lineCommands.allTextContents(),["一键启动","一键停止","一键复位"]);
  assert.equal(await page.getByRole("button",{name:/收起离散设备|展开离散设备/}).count(),0);
  assert.equal(await page.locator(".station .commands button").count(),0);
  assert.equal(await lineCommands.evaluateAll(buttons=>buttons.every(b=>b.disabled && b.title.includes("未绑定"))),true);
  const parameter = page.locator(".line-param");
  assert.equal(await parameter.locator("input").count(),1);
  assert.equal(await parameter.locator("button").count(),1);
  assert.doesNotMatch(await parameter.innerText(),/回读/);
  await page.getByText("冻结读数",{exact:true}).click();
  assert.doesNotMatch(await parameter.innerText(),/回读/);
  await page.getByText("恢复实时显示",{exact:true}).click();
  await page.locator("#pageHead button").filter({hasText:"报警记录"}).click();
  await page.locator("#alarms[open]").waitFor();
  await page.keyboard.press("Escape");
  for (const id of ["devices","templates","log"]) await go(id);
  await page.getByRole("button",{name:"冻结",exact:true}).click();
  const displayed=await page.locator(".log-row").count();
  await page.locator("#search").fill("no-match-ux-137");
  assert.equal(await page.locator(".log-row").count(),0);
  await page.getByRole("button",{name:"清除筛选"}).click();
  assert.equal(await page.locator(".log-row").count(),displayed);
  await page.getByRole("button",{name:/恢复刷新/}).click();
  // Seed only this browser tab. Exercise the rolling display limit without writing to the host.
  const statePath="**/api/state*";
  await page.route(statePath,route=>route.fulfill({status:304}));
  try {
    await page.evaluate(async()=>{
      while(pendingRefresh)await pendingRefresh;
      window.originalLogState=state;
      const logs=Array.from({length:330},(_,i)=>["2026-01-01 12:00:00","INF","模拟通讯","消息 "+i]);
      state={...state,logs,logSequence:logs.length};
      render();
    });
    const viewport=page.locator(".log-viewport");
    const atBottom=()=>viewport.evaluate(el=>el.scrollTop>0 && el.scrollHeight-el.scrollTop-el.clientHeight<=1);
    assert.equal(await page.locator(".log-row").count(),300);
    assert.ok(await atBottom());
    await viewport.hover();
    await page.mouse.wheel(0,-500);
    const latest=page.getByRole("button",{name:"回到最新",exact:true});
    await latest.waitFor();
    const row=page.locator(".log-row").filter({hasText:"消息 310"});
    const y=(await row.boundingBox()).y;
    const box=await viewport.boundingBox();
    assert.ok(y>box.y && y<box.y+box.height);
    await page.evaluate(()=>{
      state.logs.push(["2026-01-01 12:00:01","INF","模拟通讯","一条新消息"]);
      ++state.logSequence;
      render();
    });
    assert.equal((await row.boundingBox()).y,y);
    await latest.click();
    assert.ok(await atBottom());
  } finally {
    await page.evaluate(()=>{state=window.originalLogState;delete window.originalLogState;render()});
    await page.unroute(statePath);
  }
  await go("settings");
  assert.equal(await page.getByRole("button",{name:"配置访问口令"}).count(),remote?1:0);
  await page.getByText("背景主题",{exact:true}).click();
  await page.locator('[data-theme-id="blue-collage"]').click();
  await page.locator(".theme-tools input[type=range]").fill("76");
  await page.locator(".theme-tools input[type=checkbox]").check();
  await page.reload();
  assert.equal(await page.locator(".theme-tools output").textContent(),"76%");
  assert.equal(await page.locator(".theme-tools input[type=checkbox]").isChecked(),true);
  await go("lines");
  const stations = page.locator(".config-station");
  await stations.first().click();
  const dialog = page.locator("#dialog[open]");
  const editor = dialog.locator(".station-monitor-editor").first();
  await editor.getByText("移除监控").click();
  await editor.getByLabel("添加监控变量").selectOption("n");
  assert.equal(await editor.locator("legend").textContent(),"卡片监控 1 / 4");
  const mapping = dialog.getByText("默认状态映射",{exact:true});
  const status = dialog.getByLabel("状态点位（可选）").first();
  assert.equal(await mapping.count(),0);
  await status.selectOption("n");
  assert.equal(await mapping.count(),1);
  const stateCodes = [["运行 / 自动对应值","7"],["手动对应值（可选）","1"],["老化对应值（可选）","4"]];
  for (const [label,code] of stateCodes) await dialog.getByLabel(label).first().fill(code);
  await status.selectOption("");
  assert.equal(await mapping.count(),0);
  await status.selectOption("n");
  for (const [label,code] of stateCodes) assert.equal(await dialog.getByLabel(label).first().inputValue(),code);
  await status.selectOption("");
  const start = dialog.getByLabel("启动点位（可选）").first();
  assert.equal(await start.inputValue(),"");
  assert.equal(await dialog.getByLabel("启动写入值").count(),0);
  await start.selectOption("n");
  assert.equal(await dialog.getByLabel("启动写入值").count(),1);
  await dialog.locator("#accept").click();
  await dialog.waitFor({state:"hidden"});
  await go("mes");
  assert.equal(await page.locator(".station-readings>button").count(),1);
  assert.equal(await page.locator(".station .commands button[data-command=start]").count(),1);
  assert.deepEqual(await lineCommands.evaluateAll(buttons=>buttons.map(b=>b.disabled)),[false,true,true]);
  assert.equal(await page.locator(".station .commands").filter({hasText:"仅监测"}).count(),1);
  await go("lines");
  await stations.first().click();
  assert.equal(await start.inputValue(),"n");
  await start.selectOption("");
  assert.equal(await dialog.getByLabel("启动写入值").count(),0);
  // Keep a snapshot from before the save in flight while the binding is cleared.
  const saved = page.waitForResponse(r=>r.url().endsWith("/api/action"));
  const poll = page.waitForRequest("**/api/state");
  await page.route("**/api/state",async route=>{
    const response=await route.fetch();
    await saved;
    await new Promise(resolve=>setTimeout(resolve,350));
    await route.fulfill({response});
  },{times:1});
  await poll;
  await dialog.locator("#accept").click();
  await dialog.waitFor({state:"hidden"});
  await go("mes");
  assert.equal(await page.locator(".station .commands button").count(),0);
  assert.deepEqual(await lineCommands.evaluateAll(buttons=>buttons.map(b=>b.disabled)),[true,true,true]);
  await go("lines");
  await stations.first().dragTo(stations.last());
  await page.locator("#dialog[open] #accept").click();
  await stations.first().filter({hasText:"工站 b"}).waitFor();
  await go("variables");
  await page.locator(".route-list button").last().click();
  await page.locator("#tools label").filter({hasText:"模板"}).locator("select").selectOption("t");
  assert.equal(await page.locator("#dialog[open] select").first().inputValue(),"b");
  await page.click("#cancel");
  await page.locator(".route-list button").first().click();
  const bitRow=page.locator("tr").filter({hasText:"启动位"});
  assert.equal(await bitRow.locator(".point-type small").textContent(),"1 B");
  await bitRow.getByRole("button",{name:"编辑",exact:true}).click();
  assert.equal(await dialog.getByLabel("字节数").inputValue(),"1");
  const bitAddress=dialog.getByLabel("地址",{exact:true});
  await bitAddress.fill("400001.16");
  await dialog.locator("#accept").click();
  await dialog.locator(".error").filter({hasText:"位号为 0–15"}).waitFor();
  await bitAddress.fill("400001.3");
  const bitType=dialog.getByLabel("类型");
  await bitType.selectOption("UInt16");
  assert.equal(await dialog.getByLabel("字节数").inputValue(),"2");
  await dialog.locator("#accept").click();
  await dialog.locator(".error").filter({hasText:"需要 Bool 类型"}).waitFor();
  await bitType.selectOption("Bool");
  await dialog.locator("#accept").click();
  await dialog.waitFor({state:"hidden"});
  const quantity=page.getByLabel("写入 产量",{exact:true});
  await quantity.fill("55");
  await page.waitForTimeout(1100); // Allow two live refresh ticks.
  assert.equal(await quantity.inputValue(),"55");
  assert.equal(await page.locator(".write-cell").filter({has:quantity}).locator("button").isDisabled(),true);
  await go("lines");
  await stations.first().click();
  const rows=dialog.locator("article").filter({has:page.getByLabel("工站显示名")});
  // The drag test above put B first. One start click must pulse B and write A once.
  await rows.nth(0).getByLabel("启动点位（可选）").selectOption("bit");
  await rows.nth(0).getByLabel("写入方式").selectOption("pulse");
  await rows.nth(0).getByLabel("脉冲时长 ms").fill("300");
  await rows.nth(1).getByLabel("启动点位（可选）").selectOption("n");
  await rows.nth(1).getByLabel("写入方式").selectOption("hold");
  await dialog.locator("#accept").click();
  await dialog.waitFor({state:"hidden"});
  await go("mes");
  // Read the live element within one browser task. A snapshot can replace the DOM between handles.
  const measureInput=()=>page.evaluate(()=>document.querySelector(".line-param input").getBoundingClientRect().y);
  const parameterY=await measureInput();
  await lineCommands.first().click();
  assert.match(await dialog.innerText(),/整线仅下发一次/);
  assert.match(await dialog.innerText(),/\[400031\].*写入 1/);
  assert.match(await dialog.innerText(),/\[400001\.3\].*写入 1，300 ms 后回零/);
  assert.deepEqual(plcs.map(p=>p.writes.length),[0,0]);
  await dialog.locator("#accept").click();
  await dialog.waitFor({state:"hidden"});
  for(let i=0;i<100 && (plcs[0].writes.length<1 || plcs[1].writes.length<2);i++)await page.waitForTimeout(50);
  assert.deepEqual(plcs[0].writes,[["06001e0001",1]]);
  assert.deepEqual(plcs[1].writes,rmw ? [["0600000019",0x19],["0600000091",0x91]]
                                     : [["160000fff70008",0x19],["160000fff70000",0x91]]);
  await page.locator(".outcome").filter({hasText:"已确认 2 / 2"}).waitFor();
  await page.locator("#notice").waitFor({state:"hidden"});
  assert.equal(await measureInput(),parameterY);
  await page.locator(".outcome").getByRole("button",{name:"明细"}).click();
  await dialog.waitFor();
  assert.match(await dialog.innerText(),/测试线.*启动/);
  assert.ok(await dialog.locator("#accept").isHidden());
  await dialog.getByRole("button",{name:"关闭",exact:true}).click();
  await page.setViewportSize({width:390,height:844});
  assert.equal(await lineCommands.evaluateAll(buttons=>buttons.every(b=>b.getBoundingClientRect().right<=innerWidth)),true);
  assert.equal(await page.locator(".mes-tools button").evaluateAll(items=>items.length===3 && items.every(b=>b.getBoundingClientRect().right<=innerWidth)),true);
  const mobileY=await measureInput();
  const x=await page.evaluate(()=>{const el=document.querySelector(".flow-strip");el.scrollLeft=70;return el.scrollLeft});
  const stripX=()=>page.evaluate(()=>document.querySelector(".flow-strip").scrollLeft);
  assert.ok(x>0);
  await page.getByText("冻结读数",{exact:true}).click();
  assert.equal(await stripX(),x);
  assert.equal(await measureInput(),mobileY);
  await page.getByText("恢复实时显示",{exact:true}).click();
  assert.equal(await stripX(),x);
  await page.click("#navToggle");
  await go("lines");
  await page.setViewportSize({width:1780,height:920});
  await go("variables");
  for(const title of ["产量","启动位"]){
    const row=page.locator("tr").filter({hasText:title}).first();
    await row.getByRole("button",{name:"读取",exact:true}).click();
    await row.locator("td:nth-child(4)").filter({hasText:/\d|OFF|ON/}).waitFor();
  }
  await page.locator(".trend-entry").click();
  const trend=page.locator("#trendDialog");
  await trend.locator(".muted").filter({hasText:"条"}).waitFor();
  await trend.locator("select").selectOption({index:1});
  await trend.locator(".muted").filter({hasText:"条"}).waitFor();
  await trend.locator("canvas").click({position:{x:220,y:110}});
  await trend.locator("canvas").click({position:{x:350,y:120}});
  await trend.locator(".trend-info").filter({hasText:"Δt"}).waitFor();
  const savedCsv=page.waitForEvent("download");
  await trend.getByText("导出 CSV").click();
  const csv=fs.readFileSync(await (await savedCsv).path(),"utf8");
  assert.match(csv,/Unix毫秒/);
  assert.match(csv,/写入/);
  assert.match(csv,/采样/);
  if(process.env.WB_TREND_PREVIEW)await trend.screenshot({path:process.env.WB_TREND_PREVIEW});
  await trend.getByText("关闭",{exact:true}).click();
  await go("log");
  await page.getByRole("button",{name:"更多操作"}).click();
  await dialog.getByRole("button",{name:"导出操作审计"}).click();
  const savedAudit=page.waitForEvent("download");
  await dialog.getByRole("button",{name:"导出 CSV"}).click();
  const audit=fs.readFileSync(await (await savedAudit).path(),"utf8");
  assert.match(audit,/本机浏览器.*127\.0\.0\.1.*写入.*400031.*已确认/);
  await go("variables");
  await page.setViewportSize({width:390,height:844});
  await page.locator("tr:has(.point-source) td:nth-child(4) button").first().click();
  await dialog.getByText("趋势与历史").click();
  await trend.locator(".muted").filter({hasText:"条"}).waitFor();
  assert.ok(await trend.evaluate(n=>n.scrollWidth<=n.clientWidth+1));
  await trend.getByText("关闭",{exact:true}).click();
  assert.deepEqual(errors,[]);
}

async function checkRemoteLogin(page,password) {
  await page.locator("#login").waitFor();
  assert.equal(await page.locator("#app").isVisible(),false);
  const signIn=async()=>{
    await page.fill("#password",password);
    await page.locator("#login button").click();
    await page.locator("#logout").waitFor();
  };
  await signIn();
  await page.click("#logout");
  await page.locator("#login").waitFor();
  // A subsequent login must rebuild the page even without a browser reload.
  await signIn();
  await page.locator(".station .commands").first().waitFor();
  await page.click("#logout");
  await page.locator("#login").waitFor();
  await page.reload();
  await signIn();
}

async function main() {
  const exe = path.resolve(process.argv.slice(2).find(arg=>!arg.startsWith("--")) || "out/Release/CommunicationWorkbench.exe");
  fs.accessSync(exe);
  const dir = fs.mkdtempSync(path.resolve("build/Testing/browser-"));
  const file = path.join(dir,"isolated.json");
  const probe = net.createServer();
  await new Promise(resolve=>probe.listen(0,"127.0.0.1",resolve));
  const {port} = probe.address();
  const plcs=await Promise.all([mockPlc(),mockPlc()]);
  await new Promise(resolve=>probe.close(resolve));
  const config=project(plcs);
  if(streaming){
    config.devices[0].autoConnect=true;
    config.variables[0].poll=true;
    config.variables[0].period=100;
    for(let i=0;i<12;++i)config.variables.push({...config.variables[0],poll:false,key:"idle-"+i,name:"静态点"+i,address:String(400100+i)});
  }
  fs.writeFileSync(file,JSON.stringify(config));
  // Model a proxy's backend without exposing the test project to the network.
  const access={enabled:true,bind:"127.0.0.1",port};
  const password=randomBytes(16).toString("hex");
  if(remote){
    access.proxyEnabled=true;
    access.proxy="127.0.0.1";
    access.salt=randomBytes(32).toString("hex");
    access.hash=pbkdf2Sync(password,access.salt,210000,32,"sha256").toString("hex");
  }
  fs.writeFileSync(file+".access.json",JSON.stringify(access));
  const host = spawn(exe,["--serve","--project",file],{cwd:dir,windowsHide:true,stdio:["ignore","ignore","pipe"]});
  let startup="";
  host.stderr.on("data",s=>{startup=(startup+s).slice(-2000)});
  let browser;
  try {
    browser = await chromium.launch({executablePath:process.env.CHROME_PATH,args:["--no-proxy-server"]});
    const page = await browser.newPage({viewport:{width:1440,height:850}});
    page.setDefaultTimeout(8000);
    const url = "http://127.0.0.1:"+port+"/";
    for (let i=0;i<80;i++) {
      if (host.exitCode!==null) throw Error("Test host exited "+host.exitCode+" "+startup);
      if (await fetch(url).then(r=>r.ok,()=>false)) break;
      await new Promise(resolve=>setTimeout(resolve,100));
    }
    await page.goto(url);
    if(streaming) {
      await page.waitForFunction(()=>liveFeed.active() && state?.readings.find(r=>r.key==="n")?.value==="17",null,{timeout:10000});
      await page.locator(".station-readings").first().getByText("17",{exact:true}).waitFor();
      // A visitor with no session must not invalidate another user's stream.
      let reopened=0;
      page.on("request",r=>{if(r.url().endsWith("/api/events"))++reopened});
      assert.equal((await fetch(url+"api/state")).status,401);
      // Block ordinary state snapshots. The telemetry stream alone must deliver the new value.
      let unblock;
      const hold=new Promise(resolve=>unblock=resolve);
      const block=async route=>{await hold;await route.continue().catch(()=>{})};
      await page.route("**/api/state",block);
      try {
        plcs[0].word=514;
        await page.waitForFunction(()=>state.readings.find(r=>r.key==="n")?.value==="514",null,{timeout:2000});
        await page.locator(".station-readings").first().getByText("514",{exact:true}).waitFor();
        assert.equal(reopened,0);
      } finally {
        unblock();
        await page.unroute("**/api/state",block);
      }
      // More short-lived streams than the per-session limit, well inside one heartbeat.
      const statuses=await page.evaluate(async()=>{
        const out=[];
        for(let i=0;i<10;i++){
          const controller=new AbortController();
          const response=await fetch("api/events",{signal:controller.signal,
            headers:{"X-Workbench-CSRF":csrf,Accept:"text/event-stream"}});
          out.push(response.status);
          if(!response.ok)break;
          await response.body.getReader().read();
          controller.abort();
          await new Promise(resolve=>setTimeout(resolve,80));
        }
        return out;
      });
      assert.deepEqual(statuses,Array(10).fill(200));
      await page.route("**/api/events",route=>route.abort());
      await page.reload();
      await page.waitForFunction(()=>!liveFeed.active() && state?.readings.find(r=>r.key==="n")?.value==="514");
      plcs[0].word=812;
      await page.waitForFunction(()=>state.readings.find(r=>r.key==="n")?.value==="812");
      assert.equal(plcs[0].writes.length,0);
      await page.unroute("**/api/events");
      assert.equal(await page.evaluate(async()=>(await fetch("api/events")).status),403);
      await page.locator(".station-readings>button").first().click();
      await page.waitForFunction(()=>state.cadence?.key==="n" && state.cadence.count>0,null,{timeout:10000});
      await page.setViewportSize({width:390,height:844});
      await page.locator("tr:has(.inspected-variable) td:nth-child(4) button").first().click();
      await page.locator("dialog[open] [data-period-key=n]").waitFor();
      assert.match(await page.locator("dialog[open] [data-period-key=n]").textContent(),/^\d+ \/ \d+ ms$/);
      await page.keyboard.press("Escape");
      await page.setViewportSize({width:1780,height:920});
      await page.locator("dt",{hasText:"实测均值"}).first().waitFor();
      assert.match(await page.locator("dt",{hasText:"实测均值"}).first().evaluate(el=>el.nextElementSibling.textContent),/^\d+ \/ \d+ ms$/);
    }else if(remote){
      await checkRemoteLogin(page,password);
      await page.locator(".station .commands").first().waitFor();
      assert.match(await page.locator("#logout").textContent(),/只读巡检/);
      assert.equal(await page.locator("[data-command]:enabled").count(),0);
      assert.equal(await page.locator(".line-param-input:enabled").count(),0);
      await page.locator('#tabs [data-page="variables"]').click();
      assert.equal(await page.locator(".write-cell input:enabled").count(),0);
      assert.ok(await page.locator('[data-permission="configure"]').count()>0);
      assert.equal(await page.locator('[data-permission]:enabled').count(),0);
      await page.evaluate(()=>{
        for(const b of document.querySelectorAll("[data-permission]")){b.textContent="changed";b.disabled=false}
        reflectPermissions();
      });
      assert.equal(await page.locator('[data-permission]:enabled').count(),0);
    }else await check(page,plcs);
    console.log("Browser workbench smoke passed");
  } finally {
    plcs.forEach(p=>p.close());
    host.kill();
    await browser?.close();
  }
}
main().catch(error=>{console.error(error);process.exitCode=1});
