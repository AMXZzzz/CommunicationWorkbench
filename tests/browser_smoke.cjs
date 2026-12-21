// Optional UI regression. Run node tests/browser_smoke.cjs [deployed exe] with
// Playwright on NODE_PATH. Set CHROME_PATH to use an installed browser.
const assert = require("node:assert/strict");
const {spawn} = require("node:child_process");
const fs = require("node:fs");
const net = require("node:net");
const path = require("node:path");
const {chromium} = require("playwright");

function project() {
  return {
    format:"CommunicationWorkbench", version:1,
    devices:["a","b"].map((id,index)=>({
      id, name:"回环设备 "+id, endpoint:"127.0.0.1:"+(1502+index), station:"1",
      protocol:"modbus-tcp", transport:"tcp", order:"ABCD", autoConnect:false
    })),
    variables:[{key:"n", name:"产量", address:"40001", deviceId:"a", kind:"UInt16", access:"RW", poll:false, period:500}],
    templates:[{id:"t", name:"测试模板", points:[["状态","UInt16",2,"只读","","40003","st",0]]}],
    lines:[{
      id:"l", name:"测试线", mapping:["1","0","2"], kpis:[], solos:[], rules:[],
      stations:["a","b"].map(deviceId=>({id:"s"+deviceId,name:"工站 "+deviceId,deviceId,bindings:{},rules:[]}))
    }]
  };
}

async function check(page) {
  const errors = [];
  page.on("pageerror", e=>errors.push(e.message));
  const go = async id => {
    await page.locator('#tabs [data-page="'+id+'"]').click();
    await page.locator('#panel[data-page="'+id+'"]').waitFor();
    await page.locator("#panel").evaluate(panel=>Promise.allSettled(panel.getAnimations().map(a=>a.finished)));
    assert.equal(await page.evaluate(()=>document.body.scrollWidth<=innerWidth),true,id);
  };
  await page.locator(".station .commands").first().waitFor();
  assert.equal(await page.locator(".station .commands").filter({hasText:"仅监测"}).count(),2);
  assert.equal(await page.locator(".commands button").count(),0);
  await page.getByText("冻结读数",{exact:true}).click();
  await page.getByText("恢复实时显示",{exact:true}).click();
  await page.locator("#pageHead button").filter({hasText:"报警记录"}).click();
  await page.locator("#alarms[open]").waitFor();
  await page.keyboard.press("Escape");
  for (const id of ["devices","templates","log","settings"]) await go(id);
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
  const mapping = dialog.getByText("默认状态映射",{exact:true});
  const status = dialog.getByLabel("状态点位（可选）").first();
  assert.equal(await mapping.count(),0);
  await status.selectOption("n");
  assert.equal(await mapping.count(),1);
  await dialog.getByLabel("运行对应值").first().fill("7");
  await status.selectOption("");
  assert.equal(await mapping.count(),0);
  await status.selectOption("n");
  assert.equal(await dialog.getByLabel("运行对应值").first().inputValue(),"7");
  await status.selectOption("");
  const start = dialog.getByLabel("启动点位（可选）").first();
  assert.equal(await start.inputValue(),"");
  assert.equal(await dialog.getByLabel("启动写入值").count(),0);
  await start.selectOption("n");
  assert.equal(await dialog.getByLabel("启动写入值").count(),1);
  await dialog.locator("#accept").click();
  await dialog.waitFor({state:"hidden"});
  await go("mes");
  assert.equal(await page.locator(".station .commands button[data-command=start]").count(),1);
  assert.equal(await page.locator(".line-header .commands button").count(),1);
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
  assert.equal(await page.locator(".commands button").count(),0);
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
  await page.locator(".write-cell input").fill("55");
  await page.waitForTimeout(1100); // Allow two live refresh ticks.
  assert.equal(await page.locator(".write-cell input").inputValue(),"55");
  assert.equal(await page.locator(".write-cell button").isDisabled(),true);
  await page.setViewportSize({width:390,height:844});
  await page.click("#navToggle");
  await go("lines");
  assert.deepEqual(errors,[]);
}

async function main() {
  const exe = path.resolve(process.argv[2] || "out/Release/CommunicationWorkbench.exe");
  fs.accessSync(exe);
  const dir = fs.mkdtempSync(path.resolve("build/Testing/browser-"));
  const file = path.join(dir,"isolated.json");
  const probe = net.createServer();
  await new Promise(resolve=>probe.listen(0,"127.0.0.1",resolve));
  const {port} = probe.address();
  await new Promise(resolve=>probe.close(resolve));
  fs.writeFileSync(file,JSON.stringify(project()));
  fs.writeFileSync(file+".access.json",JSON.stringify({enabled:true,localOnly:true,bind:"127.0.0.1",port}));
  const host = spawn(exe,["--serve","--project",file],{cwd:dir,windowsHide:true,stdio:"ignore"});
  let browser;
  try {
    browser = await chromium.launch({executablePath:process.env.CHROME_PATH,args:["--no-proxy-server"]});
    const page = await browser.newPage({viewport:{width:1440,height:850}});
    page.setDefaultTimeout(8000);
    const url = "http://127.0.0.1:"+port+"/";
    for (let i=0;i<80;i++) {
      if (await fetch(url).then(r=>r.ok,()=>false)) break;
      await new Promise(resolve=>setTimeout(resolve,100));
    }
    await page.goto(url);
    await check(page);
    console.log("Browser workbench smoke passed");
  } finally {
    host.kill();
    await browser?.close();
  }
}
main().catch(error=>{console.error(error);process.exitCode=1});
