// Run with Node and Playwright. Optional arguments: screenshot directory, --capture (baseline).
// Every request, including session and telemetry, is intercepted. No workstation or PLC needed.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {chromium} = require("playwright");

function fixture() {
  const devices = ["雷赛 SC2", "汇川 AM600"].map((name, i) => ({
    id: "d"+i, name, protocol: "modbus-tcp", endpoint: "127.0.0.1:"+(15501+i), station: 1, order: "CDAB"
  }));
  const points = [
    ["设备状态","400001","Int16","2"], ["当前宽度","432483","Int32","156.8","mm"],
    ["目标宽度","432481","Int32","160.0","mm",true], ["调宽状态","432485","Int32","2"],
    ["自动启动","400031.0","Bool","ON","",true], ["停止","400031.2","Bool","OFF","",true],
    ["复位","400031.3","Bool","OFF","",true], ["调宽完成字","432488","UInt16","0"],
    ...Array.from({length:14}, (_,i)=>["工位计数 "+(i+1),String(400201+i),"UInt16",String(120+i)])
  ];
  const variables = [], readings = [], stations = [], kpis = [], live = {};
  for (const d of devices) {
    const key = i=>d.id+"-"+i;
    points.forEach(([name,address,kind,value,unit="",rw],i)=>{
      variables.push({name,address,kind,unit,key:key(i),deviceId:d.id,access:rw?"RW":"RO",
        byteLength:kind==="Bool"?1:kind==="Int32"?4:2,poll:true,period:i<4?200:2000});
      if (i===1 && d.id==="d1") value="151.6";
      readings.push({key:key(i),deviceId:d.id,value,lastReadValue:value,lastReadAt:Date.now(),age:i<4?"0.1s":"1.2s"});
    });
    for(const i of [1,2,3,0]) kpis.push({id:key(i),deviceId:d.id,source:"variable",
      name:points[i][0],unit:points[i][4]||"",variableKey:key(i)});
    stations.push({id:d.id,name:d.name,deviceId:d.id,bindings:{state:key(0),start:key(4),stop:key(5),reset:key(6)},
      paramBindings:{width:key(2)},rules:[]});
    live[d.id]={name:d.name,state:"run",mode:"自动",commandHints:{}};
  }
  const lines=[{id:"line",name:"调宽联测线",stations,kpis,params:[{id:"width",name:"宽度",unit:"mm"}],
    solos:[],rules:[],mapping:["2","0","3"]}];
  const templates=[{id:"t",name:"调宽控制",includes:[],points:points.slice(0,7).map(([name,addr,kind,,,rw])=>
    [name,kind,kind==="Bool"?1:kind==="Int32"?4:2,rw?"读写":"只读","",addr])}];
  const logs=Array.from({length:120},(_,i)=>["2026-12-25 10:15:"+String(i%60).padStart(2,"0")+".025",
    i%9?"INF":"WRN", i%9?"变量采集":"通讯诊断",i%9?devices[i%2].name+" · "+points[i%7][0]+" 读取成功":"等待上次请求返回，暂缓本轮采集"]);
  return {revision:1,config:{devices,variables,lines,templates},devices:devices.map(d=>({id:d.id,online:true,status:"在线"})),
    diagnostics:{d0:{frames:25,fps:2.5,rps:8,errors:1,p50:5,p95:10,timeoutRate:0,queueMs:3,maxQueueMs:12,mergeRate:36,
      degraded:"通讯超时或忙，单点补采后重试合并"},d1:{pulseWarning:"脉冲待核对 · 400031.3 · 需读回零值"}},
    protocols:["modbus-tcp"],readings,receipts:[],logs,logSequence:logs.length,
    access:{qtVersion:"6",status:"已启动",bind:"127.0.0.1",port:8000,addresses:[],hasPassword:false,remoteConfigured:false},
    mes:{activeAlarms:[],history:[],holds:[],pendingGroups:0,
      overview:{live:true,latest:new Date().setHours(10,15,36),period:200,stations:2,solos:0,running:2,offline:0},
      lines:{line:{stations:live,state:"run",badge:"运行",commandHints:{}}},
      lastOutcome:{title:"宽度 = 160.0 mm · 调宽联测线",success:2,total:2,details:[]}}};
}

async function run(browser) {
  const dir = process.argv[2], capture = process.argv.includes("--capture");
  if (dir) fs.mkdirSync(dir,{recursive:true});
  const page = await browser.newPage({reducedMotion:"reduce",locale:"zh-CN",serviceWorkers:"block"});
  page.setDefaultTimeout(4000);
  const snapshot=fixture(), errors=[], actions=[];
  let delta,version=1;
  page.on("pageerror",e=>errors.push(e.message));
  await page.route("**/*",route=>{
    const url=new URL(route.request().url()), file=url.pathname.slice(1)||"index.html";
    if(file==="api/session")return route.fulfill({json:{csrf:"mock",localSession:true}});
    if(file==="api/state"){
      const partial=route.request().headers()["if-none-match"];
      if(partial && !delta)return route.fulfill({status:304});
      const data=partial?{revision:snapshot.revision,partial:true,...delta}:snapshot;
      delta=null;
      return route.fulfill({json:data,headers:{etag:'"'+version+'"'}});
    }
    // The layout fixture provides snapshots only. The stream has its own live-host tests.
    if(file==="api/events" && route.request().method()==="GET")return route.abort();
    if(file.startsWith("api/"))actions.push(file);
    if(!/^(wallpapers\/)?[\w.-]+\.(css|js|html|png|jpg|svg)$/.test(file))return route.abort();
    return route.fulfill({path:path.join(__dirname,"../remote",file)});
  });
  await page.goto("http://workbench.test/");
  await page.locator(".station").first().waitFor();
  async function go(id) {
    await page.evaluate(id=>navigatePage(id,false),id);
    await page.locator('#panel[data-page="'+id+'"]').waitFor();
    await page.evaluate(()=>document.fonts.ready);
  }
  async function push(changes){
    Object.assign(snapshot,changes);
    delta=changes;
    version++;
    await page.evaluate(async()=>{
      while(pendingRefresh)await pendingRefresh;
      await refresh();
    });
    assert.equal(delta,null);
  }
  for (const width of [3624,1920,1660,1659,1440,1280,1255,1024,821,820,600,568,390,360,320]) {
    await page.setViewportSize({width,height:width===390?844:width===1440?866:720});
    for(const id of ["mes","variables","devices","log","lines","templates","settings"]) {
      await go(id);
      if(id==="settings" && !capture){
        assert.equal(await page.locator("#logout").isVisible(),false);
        assert.equal(await page.getByRole("button",{name:"配置访问口令"}).count(),0);
        assert.ok((await page.locator("#content").innerText()).includes("本机免登录"));
      }
      if(dir && [1440,390].includes(width))await page.screenshot({path:path.join(dir,id+"-"+width+".png")});
      if (!capture) await checkLayout(page,id,width);
    }
  }
  if (!capture) {
    await interactions(page,snapshot,go,push);
    await loading(page,snapshot,go,push);
    await productionLines(page,go,push);
    await wideWorkspace(page,go,push);
    await variableFeedback(page,go,push,dir);
    await soloCards(page,go,push,dir);
    await directProtocolForms(page,go,push);
    await sessionReset(page,go,push);
    await page.evaluate(()=>auth(false));
    for (const [width,height] of [[1440,864],[390,844],[320,640],[690,350]]){
      await page.setViewportSize({width,height});
      await checkLayout(page,"login",width);
      assert.ok(await page.locator("#password").isVisible());
      const submit=await page.locator("#login button").boundingBox();
      assert.ok(submit.y+submit.height<=height);
      if(dir && [1440,390].includes(width))await page.screenshot({path:path.join(dir,"login-"+width+".png")});
    }
  }
  assert.deepEqual(errors,[]);
  assert.deepEqual(actions,[]);
  assert.equal(await page.locator("#notice").innerText(),"");
  console.log("Browser layout checks passed");
}

// Switch accounts without reloading scripts. Only the first session opens a raw channel.
async function directProtocolForms(page,go,push){
  const data=fixture();
  const profiles={
    "mitsubishi-mc":{port:5000,order:"CDAB",modes:["tcp"],direct:true},
    "omron-fins":{port:9600,order:"CDAB",modes:["tcp"],direct:true},
    "opc-ua":{port:4840,order:"ABCD",modes:["tcp"],direct:true,opcUa:true}
  };
  for(const [protocol,p] of Object.entries(profiles)){
    data.protocols.push(protocol);
    data.config.devices.push({id:protocol,name:protocol,protocol,endpoint:"localhost:"+p.port,station:"1",order:p.order});
  }
  await push({...data,protocolOptions:profiles,revision:17});
  await go("devices");
  const saves=[];
  const respond=route=>{
    const req=route.request().postDataJSON();
    if(req.kind==="deviceFormOptions")return route.fulfill({json:profiles[req.protocol]||{modes:["tcp"],order:"ABCD"}});
    if(req.kind==="inspectAddress")return route.fulfill({json:{text:""}});
    if(req.kind==="configure"){saves.push(req.records.at(-1));return route.fulfill({json:{}})}
    return route.fallback();
  };
  await page.route("**/api/action",respond);
  const dlg=page.locator("#dialog");
  const field=name=>dlg.locator("label").filter({hasText:new RegExp("^"+name)}).locator("input,select");
  for(const [protocol,p] of Object.entries(profiles)){
    await page.evaluate(()=>recordForm("devices"));
    await field("名称").fill(protocol);
    await field("协议").selectOption(protocol);
    assert.equal(await field("站号").isVisible(),false);
    assert.equal(await field("字节序").isVisible(),!p.opcUa);
    assert.equal(await field("TCP 端口").getAttribute("placeholder"),p.port+"（协议默认）");
    const host=dlg.locator('[name="tcpHost"]');
    await host.fill(p.opcUa?"opc.tcp://localhost:14840/UA/Line":"localhost");
    await field("名称").focus();
    if(p.opcUa){
      assert.equal(await host.inputValue(),"localhost/UA/Line");
      assert.equal(await field("TCP 端口").inputValue(),"14840");
    }
    await page.locator("#accept").click();
    await dlg.waitFor({state:"hidden"});
    const sent=saves.at(-1);
    assert.equal(sent.protocol,protocol);
    assert.equal(sent.endpoint,p.opcUa?"localhost:14840/UA/Line":"localhost:"+p.port);
    assert.equal(sent.station,"1");
    assert.equal(sent.order,p.order);
  }
  await page.evaluate(()=>recordForm("variables"));
  await field("名称").fill("温度");
  for(const protocol of Object.keys(profiles)){
    await field("所属设备").selectOption(protocol);
    assert.equal(await field("类型").locator('option[value="自由协议"]').evaluate(opt=>opt.disabled && opt.hidden),true,protocol);
  }
  await field("类型").selectOption("Float");
  await field("地址").fill("ns=2;s=Temperature");
  await page.locator("#accept").click();
  await dlg.waitFor({state:"hidden"});
  assert.equal(saves.at(-1).address,"ns=2;s=Temperature");
  await page.unroute("**/api/action",respond);
}

async function sessionReset(page,go,push){
  const data=fixture();
  data.config.devices.push({id:"aux",name:"串口",protocol:"raw-serial",endpoint:"COM3"});
  data.devices.push({id:"aux",online:true,status:"在线"});
  data.config.variables.push({deviceId:"aux",key:"rx",name:"通道",kind:"自由协议",access:"RAW",poll:false});
  await push({...data,revision:18});
  await go("mes");
  const line=page.getByLabel("选择产线",{exact:true});
  await line.selectOption("line");
  await page.locator(".line-param-input").fill("165.5");
  await go("variables");
  await page.locator("#write-d0-2").fill("13");
  await page.getByRole("button",{name:"收发",exact:true}).click();
  await page.getByRole("button",{name:"返回变量"}).waitFor();
  await page.route("**/api/logout",r=>r.fulfill({json:{}}));
  await page.route("**/api/login",r=>r.fulfill({json:{csrf:"second",canConfigure:false,canOperate:false}}));
  await page.locator("#logout").click();
  await page.locator("#password").fill("fixture");
  const request=page.waitForRequest(r=>new URL(r.url()).pathname==="/api/state");
  await page.locator("#login button").click();
  assert.equal(new URL((await request).url()).search,"");
  await page.locator(".variable-table").waitFor();
  assert.ok(await page.locator("#search").isVisible());
  assert.equal(await page.locator(".write-cell input").count(),0);
  await go("mes");
  assert.equal(await line.inputValue(),"");
  assert.equal(await page.locator(".line-param-input").inputValue(),"");
  assert.ok(await page.locator(".line-param-input").isDisabled());
}

async function mobileReceipt(page,bar){
  const initial=page.viewportSize();
  const panel=page.locator("#panel");
  const position=()=>panel.evaluate(p=>[p.scrollTop,p.querySelector(".line-param input").getBoundingClientRect().y]);
  for(const [width,height] of [[390,856],[390,844],[360,800],[320,640],[568,320]]){
    await page.setViewportSize({width,height});
    const visible=await panel.evaluate((p,firstScreen)=>{
      p.scrollTop=firstScreen?0:p.scrollHeight;
      const top=document.querySelector("#mesOutcome").getBoundingClientRect().top;
      const buttons=p.querySelector(".station .commands").querySelectorAll("button");
      return [...buttons].map(button=>{
        const rect=button.getBoundingClientRect();
        const hit=document.elementFromPoint(rect.x+rect.width/2,rect.bottom-2);
        return rect.bottom<=top && button.contains(hit);
      });
    },width===390);
    assert.deepEqual(visible,[true,true,true],"Station controls clear of receipt at "+width+"x"+height);
  }
  // Dismiss a persistent failure while scrolled to the end of the shortest screen.
  const before=await position();
  await bar.getByRole("button",{name:"关闭操作回执"}).click();
  assert.ok(await bar.isHidden());
  assert.deepEqual(await position(),before);
  await page.setViewportSize(initial);
  await panel.evaluate(p=>p.scrollTop=0);
}

async function variableFeedback(page,go,push,dir){
  const data=fixture(), {mes,config,readings}=data;
  const note="0=待机 1=手动 2=自动 3=报警 4=老化 <PLC> ".repeat(24);
  const message="通讯超时，等待设备应答。".repeat(24);
  for(const p of config.variables)delete p.byteLength;
  Object.assign(config.variables[1],{note,byteLength:2});
  Object.assign(config.variables[6],{kind:"Double"});
  Object.assign(config.variables[7],{kind:"String",byteLength:37});
  Object.assign(readings[1],{error:true,value:message});
  data.protocols=["modbus-tcp","modbus-rtu","siemens-s7-1200","panasonic-mewtocol","raw-tcp","raw-serial"];
  mes.lastOutcome=null;
  await push({...data,revision:11});
  await go("variables");
  await page.locator(".route-list button").first().click();
  const row=page.locator(".variable-table tr:has(td)").nth(1);
  const value=row.locator(".reading");
  const tip=page.locator("#variableTooltip");
  await page.setViewportSize({width:1920,height:760});
  assert.deepEqual(await page.locator(".point-type small").allTextContents().then(a=>a.slice(0,8)),
    ["2 B","4 B","4 B","4 B","1 B","1 B","8 B","37 B"]);
  await row.locator(".point-source").click();
  assert.match(await page.locator(".point-detail").innerText(),/Int32 · 4 B/);
  for(const width of [1920,390,320]){
    await page.setViewportSize({width,height:740});
    assert.equal(await value.textContent(),"异常 "+message);
    assert.ok(await value.evaluate(n=>getComputedStyle(n).textOverflow==="ellipsis" &&
      n.clientWidth<n.scrollWidth && n.clientHeight>=n.scrollHeight-1));
    await checkLayout(page,"long error",width);
    await value.hover();
    await tip.waitFor();
    assert.equal(await tip.locator(".tip-value").textContent(),"异常 "+message);
    assert.equal(await tip.locator(".tip-note").textContent(),note);
    assert.ok(await tip.evaluate(n=>{const r=n.getBoundingClientRect();return r.left>=0&&r.right<=innerWidth&&r.top>=0&&r.bottom<=innerHeight}));
    if(dir && width===390)await page.screenshot({path:path.join(dir,"variable-error-390.png")});
    await value.click();
    assert.equal(await page.locator("#dialog .tip-value").textContent(),"异常 "+message);
    assert.equal(await page.locator("#dialog .tip-note").textContent(),note);
    await page.locator("#cancel").click();
  }
  Object.assign(readings[1],{error:false,value:0,lastReadValue:0});
  await push({readings});
  assert.equal(await value.textContent(),"0 mm");
  await go("mes");
  await page.mouse.move(1,1);
  const bar=page.locator("#mesOutcome");
  const input=page.locator(".line-param input").first();
  const sendWidth=page.locator(".line-param button").first();
  await input.fill("167.5");
  await push({mes:{...mes,pendingGroups:1,pendingLines:["other"],parameterTasks:[{line:"other",param:"width"}]}});
  assert.ok(await sendWidth.isEnabled(),"另一条线的回执不能锁住当前线");
  await push({mes:{...mes,parameterTasks:[{line:"line",param:"width"}]}});
  assert.ok(await sendWidth.isDisabled());
  assert.equal(await sendWidth.innerText(),"执行中");
  await push({mes});
  assert.equal(await input.inputValue(),"167.5");
  assert.ok(await sendWidth.isEnabled());
  await input.fill("");
  const y=(await input.boundingBox()).y;
  await input.evaluate(n=>window.receiptInput=n);
  assert.ok(await bar.isHidden());
  mes.lastOutcome={serial:1,title:"调宽",caption:"调宽 · 产线",total:2,success:0,complete:0,details:[]};
  await push({mes});
  assert.equal(await bar.getAttribute("data-tone"),"pending");
  assert.ok(await input.evaluate(n=>window.receiptInput===n));
  assert.equal((await input.boundingBox()).y,y);
  assert.ok(await bar.evaluate(n=>n.getBoundingClientRect().bottom<=document.querySelector("#mobileTabs").getBoundingClientRect().top));
  await bar.getByRole("button",{name:"明细"}).click();
  assert.match(await page.locator("#dialog").innerText(),/下发中/);
  Object.assign(mes.lastOutcome,{success:1,complete:2,firstError:"设备超时",details:["超时"]});
  await push({mes});
  assert.equal(await bar.getAttribute("data-tone"),"failed");
  assert.match(await page.locator("#dialog").innerText(),/部分失败[\s\S]*超时/);
  await page.locator("#cancel").click();
  await mobileReceipt(page,bar);
  await go("lines");
  for(const id of ["lines","templates","settings"]){
    await go(id);
    assert.equal(await page.locator("#mobileTabs [aria-current]").count(),id==="settings"?1:0);
    assert.equal(await page.locator("#tabs [aria-current=true]").getAttribute("data-page"),id);
    assert.ok(await bar.isHidden());
  }
  assert.deepEqual(await page.locator(".protocol-list span").allTextContents(),data.protocols);
  assert.ok(await page.locator(".protocol-list span").evaluateAll(items=>items.every(n=>
    n.offsetHeight<parseFloat(getComputedStyle(n).lineHeight)+4 && n.getBoundingClientRect().right<=innerWidth)));
  await go("mes");
  assert.ok(await bar.isHidden());
  await page.mouse.move(1,1);
  Object.assign(mes.lastOutcome,{serial:2,success:2,firstError:"",checking:true,details:["完成"]});
  await push({mes});
  assert.equal(await bar.getAttribute("data-tone"),"pending");
  assert.match(await bar.innerText(),/扩展核对中/);
  Object.assign(mes.lastOutcome,{checking:false,postError:"确认字写入失败"});
  await push({mes});
  assert.equal(await bar.getAttribute("data-tone"),"failed");
  assert.match(await bar.innerText(),/后续操作失败/);
  Object.assign(mes.lastOutcome,{serial:3,postError:""});
  await push({mes});
  assert.equal(await bar.getAttribute("data-tone"),"success");
  await page.locator(".station-readings button").first().hover();
  await tip.waitFor();
  assert.equal(await tip.locator(".tip-note").textContent(),note);
  assert.equal(await tip.locator(".tip-value").textContent(),"0 mm");
  await page.keyboard.press("Escape");
  assert.ok(await tip.isHidden());
  await bar.locator(".restore").waitFor({timeout:8000});
  await bar.locator(".restore").click();
  assert.ok(await bar.getByRole("button",{name:"明细"}).isVisible());
  assert.equal((await input.boundingBox()).y,y);
}

async function soloCards(page,go,push,dir) {
  const data=fixture(), line=data.config.lines[0];
  data.mes.lastOutcome=null;
  Object.assign(data.mes.overview,{solos:2,offline:2});
  const aux=[
    {id:"compressor",name:"空压机变频器",protocol:"panasonic-mewtocol",endpoint:"192.168.0.90:9094"},
    {id:"lift",name:"升降台伺服",protocol:"modbus-tcp",endpoint:"192.168.0.91:502"}
  ];
  for(const d of aux){
    data.config.devices.push(d);
    data.devices.push({id:d.id,online:false,status:"离线"});
    const metrics=["当前位置","实时转速"].map((label,i)=>{
      const key=d.id+"-"+i,unit=i?"rpm":"pls";
      data.config.variables.push({deviceId:d.id,key,name:label,unit,kind:"Int16",address:String(400001+i),access:"RO",poll:true,period:200});
      return {label,variableKey:key,unit};
    });
    line.solos.push({id:d.id,deviceId:d.id,metrics});
  }
  await push({...data,revision:12});
  await go("mes");
  const grid=page.locator(".solo-grid");
  assert.deepEqual(await grid.locator(".badge.offline").allTextContents(),["离线","离线"]);
  assert.match(await grid.locator(".station-link").first().getAttribute("title"),/panasonic-mewtocol/);
  for(const width of [1024,680,390,320]){
    await page.setViewportSize({width,height:820});
    await checkLayout(page,"solo",width);
    const boxes=await grid.locator(".card").evaluateAll(cards=>cards.map(c=>{
      const card=c.getBoundingClientRect(),get=sel=>c.querySelector(sel);
      const badge=get(".badge").getBoundingClientRect(),edit=get("button").getBoundingClientRect();
      const link=get(".station-link"),endpoint=link.lastElementChild;
      return {top:card.top,height:card.height,metric:c.lastElementChild.getBoundingClientRect().top-card.top,
        aligned:Math.abs(badge.top+badge.height/2-edit.top-edit.height/2)<1 && badge.right<=edit.left,
        address:endpoint.textContent,full:endpoint.scrollWidth<=endpoint.clientWidth+1};
    }));
    assert.equal(boxes[0].top===boxes[1].top,width>=680);
    assert.equal(boxes[0].height,boxes[1].height);
    assert.equal(boxes[0].metric,boxes[1].metric);
    boxes.forEach((box,i)=>{
      assert.ok(box.aligned && box.full,"solo card at "+width+"px "+JSON.stringify(box));
      assert.equal(box.address,aux[i].endpoint);
    });
    if(dir && [680,390].includes(width))await grid.screenshot({path:path.join(dir,"solo-"+width+".png")});
  }
  for(const d of data.devices)Object.assign(d,{online:true,status:"在线"});
  data.mes.lines.line.solos={lift:{stale:true}};
  data.mes.overview.offline=0;
  await push({devices:data.devices,mes:data.mes});
  assert.equal(await grid.locator(".badge.run").textContent(),"在线");
  assert.equal(await grid.locator(".badge.stop").textContent(),"未更新");
  line.solos[1].name="二号升降台伺服驱动器（下板侧辅助设备）";
  await push({config:data.config,revision:13});
  await checkLayout(page,"solo long name",320);
  assert.equal(await grid.locator("h3").last().getAttribute("title"),line.solos[1].name);
  await grid.getByRole("button",{name:"编辑"}).last().click();
  assert.equal(await page.locator("#dialog select").first().inputValue(),"lift");
  await page.locator("#cancel").click();
  data.config.devices.pop();
  await push({config:data.config,revision:14});
  assert.equal(await grid.locator(".card").last().locator(".badge").count(),0);
  assert.equal(await grid.locator(".station-link").last().textContent(),"设备已移除");
  const device={id:"aux",name:"TCP 设备",protocol:"raw-tcp",endpoint:"127.0.0.1:19601"};
  data.config.devices.push(device);
  const link={id:device.id,online:true,status:"在线"};
  data.devices.push(link);
  const plc=line.solos[0];
  Object.assign(aux[0],{name:"PLC 设备",protocol:"modbus-tcp",endpoint:"127.0.0.1:19602"});
  const plcValues=[];
  plc.metrics=[["当前宽度","160.0","mm"],["目标宽度","160.0","mm"],["运行信号","ON",""],["累计数量","1258","pcs"]].map(([label,value,unit],i)=>{
    const key="plc-"+i;
    data.config.variables.push({deviceId:plc.deviceId,key,name:label,unit,kind:i===2?"Bool":"UInt16",address:String(400005+i),access:"RO",poll:true,period:200});
    plcValues.push({key,value,lastReadValue:value,lastReadAt:Date.now()});
    return {label,variableKey:key,unit};
  });
  line.solos=[{id:"channel",deviceId:device.id,metrics:[]},plc];
  data.mes.lines.line.solos={channel:{stale:false}};
  data.readings.push(...plcValues);
  await push({...data,revision:15});
  assert.equal(await grid.locator(".solo-empty").textContent(),"未配置自由协议通道");
  assert.deepEqual(await grid.locator(".solo-reading strong").allTextContents(),plcValues.map(v=>v.value));
  assert.deepEqual(await grid.locator(".solo-reading small").allTextContents(),["mm","mm","pcs"]);
  await grid.locator(".solo-metrics button").first().click();
  await page.locator(".inspected-variable").waitFor();
  await go("mes");
  const channel={deviceId:device.id,key:"rx",name:"通道 01",kind:"自由协议",access:"RAW",poll:false};
  data.config.variables.push(channel);
  const r={key:channel.key,observedAt:0,rawBytes:0,rawHex:false,value:"",updated:""};
  data.readings.push(r);
  await push({config:data.config,readings:data.readings,revision:16});
  const preview=grid.locator(".channel-preview"),raw=grid.locator(".solo-channel");
  const originalHeight=(await raw.boundingBox()).height;
  assert.equal(await preview.isDisabled(),true);
  assert.equal(await preview.textContent(),"暂无接收数据");
  assert.equal(await raw.locator(".channel-name").textContent(),channel.name);
  const send=async fields=>{
    Object.assign(r,fields);
    await push({readingPatch:[r]});
    assert.equal((await raw.boundingBox()).height,originalHeight);
  };
  await send({observedAt:new Date().setHours(12,0,3,127),updated:"12:00:03"});
  assert.equal(await preview.textContent(),"空报文");
  assert.match(await raw.locator(".channel-meta").textContent(),/文本0 B/);
  const payload="<span>DATA</span>\r\n\t"+"测量".repeat(500);
  await send({value:payload,rawBytes:Buffer.byteLength(payload)});
  assert.ok((await preview.textContent()).startsWith("<span>DATA</span>↵⇥"));
  assert.equal(await raw.locator(".channel-meta span").last().textContent(),Buffer.byteLength(payload)+" B");
  assert.equal(await raw.locator("time").textContent(),"12:00:03.127");
  await send({observedAt:r.observedAt+1});
  assert.equal(await raw.locator("time").textContent(),"12:00:03.128");
  await checkLayout(page,"long raw packet",320);
  await preview.click();
  const frame=page.locator("#dialog .packet-detail pre");
  assert.equal(await frame.textContent(),payload);
  assert.equal(await frame.locator("*").count(),0);
  await checkLayout(page,"raw packet detail",320);
  if(dir)await page.locator("#dialog").screenshot({path:path.join(dir,"raw-detail-320.png")});
  await send({value:"FF 00 02",rawHex:true,rawBytes:3});
  assert.equal(await frame.textContent(),payload);
  await page.keyboard.press("Escape");
  assert.equal(await preview.textContent(),"FF 00 02");
  assert.match(await raw.locator(".channel-meta").textContent(),/HEX3 B/);
  await page.getByRole("button",{name:"冻结读数"}).click();
  await send({value:"DATA,005,160.0,ON",rawHex:false,rawBytes:17});
  assert.equal(await preview.textContent(),"FF 00 02");
  await page.getByRole("button",{name:"恢复实时显示"}).click();
  assert.equal(await preview.textContent(),r.value);
  for(const width of [320,390,680,1440]){
    await page.setViewportSize({width,height:820});
    await checkLayout(page,"raw/PLC cards",width);
    if(dir && [390,1440].includes(width))await grid.screenshot({path:path.join(dir,"raw-"+width+".png")});
  }
  const theme=await page.locator("#themePicker").inputValue();
  await page.selectOption("#themePicker","light");
  link.online=false;
  await push({devices:data.devices});
  assert.equal(await grid.locator(".card").first().locator(".badge").textContent(),"离线");
  assert.match(await raw.textContent(),/历史数据/);
  assert.equal(await preview.textContent(),r.value);
  await checkLayout(page,"raw offline light",1440);
  if(dir)await grid.screenshot({path:path.join(dir,"raw-light-1440.png")});
  await page.selectOption("#themePicker",theme);
  link.online=true;r.stale=true;
  await push({devices:data.devices,readings:data.readings});
  assert.match(await raw.textContent(),/历史数据/);
  await send({stale:false,observedAt:r.observedAt+1000,updated:"12:00:04"});
  assert.doesNotMatch(await raw.textContent(),/历史数据/);
  Object.assign(device,{protocol:"raw-serial",endpoint:"COM3"});
  channel.name="自由协议通道".repeat(12);
  await push({config:data.config,revision:17});
  await checkLayout(page,"serial solo",1440);
  assert.equal(await raw.locator(".channel-name").getAttribute("title"),channel.name);
}

async function checkLayout(page,id,width) {
  const issues=await page.evaluate(()=>{
    const problems=[];
    // The flow arrows extend outside each card. Check the content and its containing panel.
    const surfaces=["body","body>header","#pageHead","#filters","#tools","#panel",".table-body",
      ".device-grid",".device-card",".device-card>.actions",".link-stats",".link-metric",".link-detail",".point-detail",".variable-table td .actions",
      ".variable-table",".registers",".log-viewport",".topology",".station-top",".station-link",
      ".line-section",".metric-owner",".line-header",".point-bindings",".engine-overview",
      ".station-title",".station-readings",".station-head",".station .commands",".station-face",".flow-heading",".line-general",
      ".solo-grid .card",".solo-title",".channel-heading",".channel-preview",".packet-detail",".solo-metrics",
      "#dialog[open]",".line-editor",".command-settings"];
    for(const node of document.querySelectorAll(surfaces.join(","))){
      if(node.clientWidth && node.scrollWidth>node.clientWidth+1)
        problems.push([node.id||node.className||node.tagName,node.scrollWidth,node.clientWidth]);
    }
    // Measure both ResizeObserver states synchronously, including a stale nav after rotation.
    for(const nav of document.querySelectorAll(".flow-heading .flow-nav")){
      const head=nav.parentElement,initial=nav.hidden;
      nav.hidden=true;
      const withoutNav=head.getBoundingClientRect().height;
      nav.hidden=false;
      const withNav=head.getBoundingClientRect().height;
      nav.hidden=initial;
      if(withNav!==withoutNav)problems.push(["flow heading shifted",withNav,withoutNav]);
    }
    for(const card of document.querySelectorAll(".device-grid>*")){
      if(innerWidth>560 && card.offsetWidth>308)problems.push(["device width",card.offsetWidth]);
    }
    // A child can spill into the next table column even if the table as a whole fits.
    for(const controls of document.querySelectorAll(".variable-table td .actions,.device-card>.actions")){
      const cell=(controls.closest("td")||controls).getBoundingClientRect();
      let prev;
      for(const n of controls.children){
        const r=n.getBoundingClientRect();
        if(!r.width)continue;
        if(r.left<cell.left-1 || r.right>cell.right+1 || (prev && prev.bottom>r.top && prev.right>r.left+1))
          problems.push(["controls overlap",n.textContent,r.left,r.right]);
        prev=r;
      }
    }
    for(const card of document.querySelectorAll(".station")){
      const config=card.classList.contains("config-station");
      const bounds=card.getBoundingClientRect();
      if(bounds.width>(config?274:318)+1)problems.push(["card width",bounds.width]);
      const controls=card.querySelector(config?".point-bindings":".commands");
      const rect=controls.getBoundingClientRect();
      if(rect.bottom>bounds.bottom || controls.scrollHeight>controls.clientHeight+1)problems.push(["card controls",rect.bottom,bounds.bottom]);
      if(config && new Set([...controls.children].map(b=>b.offsetTop)).size!==1)problems.push(["binding wrapped"]);
      if(!config){
        const rows=card.querySelectorAll(".station-readings>*");
        if(new Set([...rows].map(row=>row.offsetTop)).size!==rows.length)problems.push(["readings must be one per row"]);
      }
    }
    for(const b of document.querySelectorAll("#pageHead button,#filters :is(select,input,button),.variable-table button,.line-param>button,.line-header button")){
      const rect=b.getBoundingClientRect();
      if(rect.width && (rect.left< -1 || rect.right>innerWidth+1))problems.push([b.textContent,rect.left,rect.right]);
    }
    return problems;
  });
  assert.deepEqual(issues,[],id+" at "+width+"px "+JSON.stringify(issues));
}

async function wideWorkspace(page,go,push) {
  const data=fixture();
  const serial=data.config.devices[1];
  Object.assign(serial,{protocol:"modbus-rtu",endpoint:"COM26 · 115200-8-N-1 · RS485",station:0});
  data.devices[1]={id:serial.id,online:false,status:"重连中",error:"连接超时，请检查串口及通信参数。"};
  data.config.variables[1].period=3600000;
  Object.assign(data.readings[1],{age:"123.4s",stale:true});
  await push({...data,revision:6});
  await page.setViewportSize({width:3624,height:850});
  await go("devices");
  const cards=page.locator(".device-card");
  assert.equal(await cards.count(),2);
  assert.equal(await cards.last().locator("dd").nth(2).innerText(),"0");
  assert.equal(await cards.last().locator("dd").nth(1).getAttribute("title"),serial.endpoint);
  await checkLayout(page,"serial device",3624);
  await cards.first().getByRole("button",{name:"变量",exact:true}).click();
  const rows=page.locator(".variable-table tr:has(td)");
  assert.equal(await rows.count(),22);
  const routes=page.locator(".route-list button");
  await routes.first().click();
  assert.equal(await rows.count(),44);
  const detail=page.locator(".point-detail");
  for(const width of [3624,1660,1659,1280,390]){
    await page.setViewportSize({width,height:750});
    assert.equal(await detail.isVisible(),width>=1660);
    if(width===3624)assert.ok((await page.locator(".variable-table").boundingBox()).width<=1200);
    await checkLayout(page,"long polling interval",width);
  }
  await page.setViewportSize({width:1920,height:750});
  await rows.nth(1).locator(".point-source").click();
  assert.match(await detail.innerText(),/当前宽度/);
  assert.equal(await detail.locator(".point-current").getAttribute("data-tone"),"stop");
  await page.locator(".variable-table tr[aria-current=true]").press("ArrowDown");
  assert.equal(await detail.locator("h2").innerText(),"目标宽度");
  assert.match(await detail.innerText(),/432481/);
  const input=page.locator("#write-d0-2");
  await input.fill("149.3");
  Object.assign(data.readings[2],{value:"152.0",updated:"10:31:02"});
  await push({readings:data.readings});
  assert.equal(await detail.locator(".point-current strong").innerText(),"152.0 mm");
  assert.match(await detail.innerText(),/10:31:02/);
  assert.equal(await input.inputValue(),"149.3");
  assert.ok(await input.evaluate(n=>n===document.activeElement));
  await routes.last().click();
  assert.equal(await rows.count(),22);
  assert.equal(await detail.locator("h2").innerText(),"设备状态");
  assert.equal(await detail.locator(".point-current").getAttribute("data-tone"),"offline");
  assert.ok((await detail.textContent()).includes(serial.endpoint));
  assert.ok(await page.locator("#write-d1-2 + button").isDisabled());
  await page.locator("#search").fill("不存在的变量");
  await page.getByText(/没有匹配的变量/).waitFor();
  assert.equal(await detail.count(),0);
}

async function productionLines(page,go,push) {
  const data=fixture();
  await push({...data,revision:4});
  await go("lines");
  await page.selectOption("#themePicker","sky-mirror-train");
  await page.evaluate(()=>setWallpaperOptions(0,false));
  const stations=page.locator(".config-station");
  const groups=page.locator(".metric-groups section");
  const general=page.locator(".line-general");
  assert.match(await general.textContent(),/线主控.*1 个可下发参数/);
  assert.equal(await stations.count(),2);
  assert.deepEqual(await groups.locator("h4 span").allTextContents(),["雷赛 SC2","汇川 AM600"]);
  for(const group of await groups.all())
    assert.deepEqual(await group.locator(".metric-row .mono").allTextContents(),["432483","432481","432485","400001"]);
  assert.deepEqual(await stations.last().locator(".bound b").allTextContents(),["400001","400031.0","400031.2","400031.3"]);
  for(const width of [3657,1920,1366,1024,820,390,320]) {
    await page.setViewportSize({width,height:width<500?844:820});
    await checkLayout(page,"line dashboard",width);
    assert.equal(await page.locator(".line-index").isVisible(),width>1180);
    const cards=await stations.evaluateAll(ns=>ns.map(n=>n.getBoundingClientRect().toJSON()));
    if(width>=820){
      assert.equal(cards[0].y,cards[1].y);
      assert.equal(cards[0].width,274);
      assert.equal(cards[0].height,158);
      assert.equal(cards[1].x-cards[0].x,304);
      assert.equal((await groups.first().boundingBox()).y,(await groups.last().boundingBox()).y);
      const [metrics,rules]=await Promise.all(["kpis","rules"].map(c=>page.locator(".line-section."+c).boundingBox()));
      assert.ok(rules.height < metrics.height*.6,"empty rules must not stretch to the height of all KPIs");
    }else{
      assert.ok(cards[0].y+cards[0].height<cards[1].y);
      assert.equal(await page.locator(".topology .flow-strip").evaluate(n=>n.scrollWidth-n.clientWidth),0);
    }
    if(width===1366||width===320){
      await general.click();
      assert.equal(await page.locator("#dialog[open]").getByLabel("产线名称").inputValue(),data.config.lines[0].name);
      await page.keyboard.press("Escape");
      await stations.last().click();
      const row=page.locator('#dialog[open] [data-item="d1"] .editor-heading');
      await row.waitFor();
      await page.waitForFunction(()=>{
        const pos=document.querySelector('[data-item="d1"] .editor-heading').getBoundingClientRect();
        return pos.top>=document.querySelector(".line-tabs").getBoundingClientRect().bottom && pos.bottom<document.querySelector("#dialog footer").getBoundingClientRect().top;
      });
      await checkLayout(page,"station editor",width);
      await page.keyboard.press("Escape");
      for(const role of ["state","start","stop","reset"]){
        const control=stations.last().locator('button[data-role="'+role+'"]');
        await control.hover();
        assert.ok(await control.locator("b").isVisible());
        await control.click();
        const select=page.locator('#dialog[open] [data-item="d1"] .binding-editor[data-role="'+role+'"] select').first();
        await select.waitFor();
        await page.waitForFunction(()=>document.activeElement.closest(".binding-editor"));
        assert.equal(await select.evaluate(n=>n===document.activeElement),true);
        assert.equal(await select.inputValue(),data.config.lines[0].stations[1].bindings[role]);
        await page.keyboard.press("Escape");
      }
    }
  }
  const line=data.config.lines[0];
  const extra={...line,id:"extra",name:"扩展产线",params:[],kpis:[{name:"节拍",source:"constant",constant:0}],
    stations:Array.from({length:6},(_,i)=>({id:"st-"+i,name:"工站 "+i,deviceId:"d0",bindings:{state:"missing"}}))};
  data.config.lines.push(extra);
  await push({revision:5,config:data.config});
  await page.setViewportSize({width:1280,height:830});
  await page.locator(".line-index button").last().click();
  assert.equal(await stations.count(),6);
  assert.equal(await stations.first().locator(".invalid b").innerText(),"已失效");
  assert.equal(await stations.first().locator(".optional").count(),3);
  assert.equal(await groups.locator(".metric-row .mono").innerText(),"0");
  await page.getByRole("button",{name:"下一工站"}).click();
  assert.ok(await page.locator(".topology .flow-strip").evaluate(n=>n.scrollLeft>0));
  await go("mes");
  const six=page.locator('.flow-strip[data-line="extra"] .station');
  assert.equal(await six.count(),6);
  assert.ok((await six.first().boundingBox()).width<=266);
  await page.setViewportSize({width:3624,height:920});
  assert.equal((await six.first().boundingBox()).width,266);
  assert.equal((await page.locator('.flow-strip[data-line="line"] .station').first().boundingBox()).width,318);
  await go("lines");
  await page.setViewportSize({width:390,height:820});
  await checkLayout(page,"multiple lines",390);
  await page.locator(".line-index button").first().click();
  assert.equal(await stations.count(),2);
  await go("mes");
  for (const width of [390,820,1024,1440]) {
    await page.setViewportSize({width,height:820});
    const input=page.locator(".line-param input").first();
    const first=(await input.boundingBox()).y;
    data.mes.lines.line.guide={page:"lines",message:"检查产线的点位绑定"};
    await push({mes:data.mes});
    assert.equal((await input.boundingBox()).y,first,"guide appeared at "+width);
    delete data.mes.lines.line.guide;
    await push({mes:data.mes});
    assert.equal((await input.boundingBox()).y,first,"guide cleared at "+width);
  }
}

async function interactions(page,snapshot,go,push) {
  const click=name=>page.getByRole("button",{name,exact:true}).click();
  const input=page.locator(".line-param input").first();
  const y=()=>input.evaluate(n=>n.getBoundingClientRect().y);
  const scroll=()=>page.locator(".flow-strip").first().evaluate(n=>[n.scrollLeft,document.querySelector("#panel").scrollTop]);
  await page.setViewportSize({width:390,height:720});
  await go("mes");
  await input.fill("168.5");
  const initialY=await y();
  await input.evaluate(n=>{n.setSelectionRange(1,3);window.draft=n});
  const readings=snapshot.readings;
  readings[1].lastReadValue=readings[1].value="158.1";
  await push({readings});
  assert.equal(await page.evaluate(()=>document.activeElement===draft && draft.selectionStart===1 && draft.selectionEnd===3),true);
  const value=page.locator(".station-readings strong").first();
  assert.equal(await value.textContent(),"158.1");
  await click("冻结读数");
  readings[1].lastReadValue=readings[1].value="159.9";
  snapshot.mes.lastOutcome=null;
  await push({readings,mes:snapshot.mes});
  assert.equal(await value.textContent(),"158.1");
  assert.equal(await y(),initialY);
  await click("恢复实时显示");
  assert.equal(await y(),initialY);
  assert.equal(await value.textContent(),"159.9");
  await click("下一工站");
  await page.locator("#panel").evaluate(n=>n.scrollTop=95);
  const position=await scroll();
  assert.ok(position[0]>250 && position[1]>0);
  await page.locator(".station").nth(1).locator(".station-readings button").first().click();
  const selected=page.locator("tr:has(.inspected-variable)");
  assert.match(await selected.innerText(),/AM600/);
  assert.match(await selected.innerText(),/432483/);
  await checkLayout(page,"inspected variable",390);
  await click("返回 MES 监控");
  assert.deepEqual(await scroll(),position);
  assert.equal(await input.inputValue(),"168.5");
  await page.locator(".line-param button").click();
  assert.match(await page.locator("#dialog[open]").innerText(),/运行中.*雷赛 SC2.*汇川 AM600/);
  await click("取消");
  await click("上一工站");
  assert.equal((await scroll())[0],0);
  const line=snapshot.config.lines[0];
  line.params.push(...["二轨宽度","皮带速度","等待时间","计数"].map((name,i)=>({name,id:"p"+i})));
  await push({revision:2,config:snapshot.config});
  assert.equal(await page.locator(".line-param").count(),5);
  for(const width of [320,390,1024,1440]){
    await page.setViewportSize({width,height:810});
    await checkLayout(page,"five parameters",width);
    const boxes=await page.locator(".line-param input").evaluateAll(els=>els.map(n=>n.getBoundingClientRect().toJSON()));
    assert.ok(boxes.every(b=>b.width<=161 && b.width>=80));
    assert.equal(boxes[0].y===boxes[1].y,width>=1024);
  }
  await go("variables");
  await page.locator(".route-list button").first().click();
  await page.keyboard.press("Control+f");
  assert.equal(await page.evaluate(()=>document.activeElement.id),"search");
  await page.keyboard.type("AM600");
  assert.equal(await page.locator(".variable-table td:first-child").count(),22);
  await page.keyboard.press("Escape");
  assert.equal(await page.locator(".variable-table td:first-child").count(),44);
  const write=page.locator('[id="write-d1-2"]');
  await write.scrollIntoViewIfNeeded();
  await write.fill("123.4");
  const top=await write.evaluate(n=>{window.draft=n;n.setSelectionRange(2,4);return n.closest(".table-body").scrollTop});
  assert.ok(top>0);
  assert.ok(await page.locator(".variable-table th").first().evaluate(n=>
    Math.abs(n.getBoundingClientRect().top-n.closest(".table-body").getBoundingClientRect().top)<2));
  readings[1].error=true;
  await push({readings});
  assert.equal(await page.locator(".reading.alarm").count(),1);
  assert.equal(await page.evaluate(()=>document.activeElement===draft && draft.selectionStart===2 && draft.selectionEnd===4),true);
  assert.equal(await write.evaluate(n=>n.closest(".table-body").scrollTop),top);
  await write.press("Enter");
  assert.match(await page.locator("#dialog[open]").innerText(),/汇川 AM600.*目标宽度.*432481/);
  await click("取消");
  assert.equal(await write.inputValue(),"123.4");
  await page.setViewportSize({width:360,height:720});
  await go("devices");
  await click("更多操作");
  await click("编辑 JSON");
  assert.ok(await page.locator("#dialog[open] textarea").isVisible());
  await click("取消");
  await click("连接失败 0");
  await click("清除筛选");
  assert.equal(await page.locator(".device-card").count(),2);
  const summaries=page.locator(".device-card .link-stats"), summary=summaries.first();
  assert.deepEqual(await summary.locator("strong").allTextContents(),["10.0 ms","0.0%","1"]);
  assert.equal(await summary.locator("strong.stop").count(),1);
  assert.match(await summaries.last().textContent(),/脉冲待核对/);
  assert.doesNotMatch(await summary.textContent(),/合并节省|寄存器/);
  await summary.click();
  const diagnostic=page.locator("#dialog[open] .link-detail");
  assert.deepEqual(await diagnostic.locator("dd").allTextContents(),
    ["5.0 ms","10.0 ms","3.0 ms","12 ms","2.5 帧/s","8.0 寄存器/s","36%","0.0%","1 / 25 帧"]);
  await checkLayout(page,"mobile diagnostics",360);
  const original=snapshot.diagnostics;
  await push({diagnostics:{d0:{frames:4,errors:4,p50:-1,p95:-1,timeoutRate:100}}});
  assert.equal(await diagnostic.locator("dd").last().textContent(),"4 / 4 帧");
  assert.deepEqual(await summary.locator("strong").allTextContents(),["—","100.0%","4"]);
  assert.match(await summaries.last().textContent(),/暂无采样/);
  await page.keyboard.press("Escape");
  await push({diagnostics:original});
  await go("lines");
  await page.locator(".config-station").first().click();
  await page.locator("#dialog[open]").waitFor();
  assert.equal(await page.locator("#dialog").evaluate(n=>n.scrollWidth<=n.clientWidth+1),true,"narrow station editor");
  await page.keyboard.press("Escape");
  await go("log");
  await click("冻结");
  const log=page.locator(".log-viewport");
  await log.evaluate(n=>{window.frozenPane=n;n.scrollTop=120});
  await push({logs:snapshot.logs.concat([["10:20:55","INF","模拟","新消息"]]),logSequence:snapshot.logSequence+1});
  assert.equal(await log.evaluate(n=>n.scrollTop),120);
  assert.equal(await log.evaluate(n=>n===window.frozenPane),true);
  assert.equal(await page.locator("#frozenCount").textContent(),"1");
  await checkLayout(page,"frozen log",360);
  await page.getByRole("button",{name:/恢复刷新/}).click();
  await click("更多操作");
  await click("清空日志");
  assert.match(await page.locator("#dialog[open]").innerText(),/清空所有会话/);
  await click("取消");
}

async function loading(page,snapshot,go,push){
  await page.evaluate(()=>{localSession=false;auth(true)});
  await page.setViewportSize({width:320,height:668});
  for(const theme of ["light","blue-collage"]){
    await page.selectOption("#themePicker",theme);
    await go("mes");
    assert.equal(await page.locator("html").evaluate(el=>el.hasAttribute("data-light")),theme==="light");
    if(theme==="light"){
      const send=page.locator(".line-param button").first();
      await page.locator(".line-param input").first().fill("");
      assert.ok(await send.isDisabled());
      assert.equal(await send.evaluate(el=>getComputedStyle(el).opacity),"1");
    }
    await checkLayout(page,theme,320);
    await go("variables");
    await checkLayout(page,theme,320);
  }
  await go("mes");
  const mes=snapshot.mes;
  const devices=snapshot.devices;
  devices[0]={id:"d0",online:false,status:"重连中"};
  mes.lines.line.stations.d0={name:"雷赛 SC2",state:"offline",commandHints:{start:"设备离线"}};
  await push({devices,mes});
  const station=page.locator(".station").first();
  assert.equal(await station.locator(".station-readings strong").first().textContent(),"—");
  assert.ok(await station.getByRole("button",{name:"启动",exact:true}).isDisabled());
  await go("variables");
  const variables=snapshot.config.variables, readings=snapshot.readings;
  for(let i=0;i<256;i++){
    const key="extra"+i;
    variables.push({...variables[1],key,name:"监控变量 "+i,address:String(401000+i*2)});
    readings.push({...readings[2],key});
  }
  await push({revision:3,config:snapshot.config,readings});
  await page.setViewportSize({width:1440,height:860});
  assert.equal(await page.locator(".variable-table .reading").count(),300);
  const last=page.locator(".variable-table tr").last();
  await last.scrollIntoViewIfNeeded();
  const lastY=await last.evaluate(n=>{window.lastRow=n;return n.getBoundingClientRect().y});
  for(let i=0;i<3;i++){
    readings.at(-1).value=String(101+i);
    await push({readings});
    assert.equal(await last.evaluate(n=>window.lastRow===n),true);
    assert.equal(await last.evaluate(n=>n.getBoundingClientRect().y),lastY);
    assert.equal(await last.locator(".reading").textContent(),(101+i)+" mm");
  }
  assert.ok(await page.locator('[id="write-d0-2"] + button').isDisabled());
  await page.locator("#tools label").filter({hasText:"筛选"}).locator("select").selectOption("error");
  assert.equal(await page.locator(".variable-table .reading").count(),1);
  readings[1].error=false;
  await push({readings});
  assert.equal(await page.locator(".variable-table .reading").count(),0);
  await page.evaluate(()=>say("测试反馈"));
  await page.getByRole("button",{name:"关闭提示"}).click();
}

(async()=>{
  const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||undefined});
  try {await run(browser)} finally {await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1});
