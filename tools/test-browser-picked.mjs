import assert from "node:assert/strict";
import { createServer } from "node:http";
import { execFileSync } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";

const server = createServer((req, res) => {
  res.setHeader("Content-Type", "text/html; charset=utf-8");
  const url = new URL(req.url, "http://localhost");
  const variant = url.searchParams.get("type");
  const inside = variant === "button" ? '<button onclick="parentNode.remove()">Close</button>' : "";
  const text = "The palette organizer is available. ".repeat(4);
  if (url.pathname === "/embed") {
    res.end(`<iframe style="width:780px;height:460px" src="http://localhost:${server.address().port}/"></iframe>`);
    return;
  }
  const tag = variant === "modal" ? "dialog" : "div";
  res.end(`<style>.panel{position:fixed;bottom:30px;left:30px;width:280px;background:white;border:1px solid;padding:14px}main{height:180vh}</style>
    <main>Editor <article>${text}pinned version.</article></main>
    <${tag} class="panel" data-kd-fixture="target" role="dialog"><span>${text}pinned version.</span>${inside}</${tag}>
    <div class="panel" style="left:380px" role="dialog">${text}other version.</div>
    ${variant === "modal" ? '<script>document.querySelector("dialog").showModal()</script>' : ""}`);
});
await new Promise(done => server.listen(0, done));
const temp = await mkdtemp(join(tmpdir(), "kd-picked-"));
const extension = join(temp, "extension");
execFileSync("unzip", ["-q", process.argv[2], "-d", extension]);
const context = await chromium.launchPersistentContext(join(temp, "profile"), {
  executablePath: process.env.KD_CHROMIUM,
  args: ["--no-proxy-server", "--host-resolver-rules=MAP kd-fixture.test 127.0.0.1", `--disable-extensions-except=${extension}`, `--load-extension=${extension}`]
});

try {
  const page = context.pages()[0];
  const worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker");
  const cdp = await context.newCDPSession(page);
  let sequence = 0;

  async function openPopup() {
    await worker.evaluate(() => chrome.action.openPopup());
    const {targetInfos} = await cdp.send("Target.getTargets");
    const target = targetInfos.find(t => t.url.endsWith("/popup.html"));
    assert.ok(target, "Chrome toolbar popup opened");
    return (await cdp.send("Target.attachToTarget", {targetId:target.targetId})).sessionId;
  }
  async function popupCommand(sessionId, method, params) {
    const id = ++sequence;
    let listener;
    const answer = new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("Popup did not reply to " + method)), 2500);
      listener = message => {
        if (message.sessionId !== sessionId) return;
        const data = JSON.parse(message.message);
        if (data.id !== id) return;
        clearTimeout(timer);
        if (data.error) reject(new Error(data.error.message));
        else resolve(data.result);
      };
      cdp.on("Target.receivedMessageFromTarget", listener);
    });
    try {
      await cdp.send("Target.sendMessageToTarget", { sessionId, message: JSON.stringify({id, method, params}) });
      return await answer;
    } finally { cdp.off("Target.receivedMessageFromTarget", listener); }
  }
  async function toolbarClick(selector) {
    const session = await openPopup();
    const response = await popupCommand(session, "Runtime.evaluate", {
      expression: `(async () => {
        for (let i=0;i<20;i++) {
          const el=document.querySelector(${JSON.stringify(selector)});
          if (el && !el.disabled) {
            el.scrollIntoView({block:"nearest"});
            const r = el.getBoundingClientRect();
            await new Promise(done => setTimeout(done, 90));
            const x = r.x + r.width / 2, y = r.y + r.height / 2;
            if (el.contains(document.elementFromPoint(x,y))) return {x,y};
          }
          await new Promise(done=>setTimeout(done,50));
        }
        return null;
      })()`, awaitPromise:true, returnByValue:true
    });
    const xy = response.result.value;
    assert.ok(xy, "Enabled toolbar control " + selector);
    await popupCommand(session,"Input.dispatchMouseEvent",{type:"mousePressed",button:"left",clickCount:1,...xy});
    // The popup closes itself while processing the mouse release.
    await cdp.send("Target.sendMessageToTarget",{sessionId:session,message:JSON.stringify({
      id:++sequence, method:"Input.dispatchMouseEvent",params:{type:"mouseReleased",button:"left",clickCount:1,...xy}
    })});
  }
  const base = `http://kd-fixture.test:${server.address().port}`;
  const mode = value => worker.evaluate(mode=>chrome.storage.local.set({mode}),value);
  const ruleCount = () => worker.evaluate(async()=>Object.keys(await chrome.storage.local.get(null)).filter(k=>k.startsWith("picked:")).length);
  async function pick(frame) {
    await toolbarClick("#pick");
    await frame.locator('[data-kd-fixture="target"] span').click();
    for (let i=0;i<30 && !(await ruleCount());i++) await page.waitForTimeout(50);
    assert.equal(await ruleCount(),1);
  }
  async function removeRule() {
    await toolbarClick("#picked button");
    for (let i=0;i<90 && await ruleCount();i++) await page.waitForTimeout(50);
    assert.equal(await ruleCount(),0);
    const {targetInfos} = await cdp.send("Target.getTargets");
    const popup = targetInfos.find(t => t.url.endsWith("/popup.html"));
    if (popup) await cdp.send("Target.closeTarget", {targetId:popup.targetId});
    await page.bringToFront();
  }

  for (const variant of ["plain","button","modal","embedded"]) {
    await mode("shadow");
    await page.goto(variant === "embedded" ? base + "/embed" : base + "/?type=" + variant);
    if (variant === "plain") {
      assert.equal(await page.evaluate(() => typeof crypto.randomUUID), "undefined", "plain HTTP fixture exercises the rule-ID fallback");
    }
    const frame = variant === "embedded" ? page.frameLocator("iframe") : page;
    await pick(frame);
    assert.ok(await frame.locator('[data-kd-fixture="target"]').isVisible());
    await mode("auto");
    await frame.locator('[data-kd-fixture="target"]').waitFor({state:"hidden",timeout:4500});
    await page.reload();
    await frame.locator('[data-kd-fixture="target"]').waitFor({state:"hidden",timeout:4500});
    assert.ok(await frame.locator("article").isVisible());
    assert.ok(await frame.locator(".panel").last().isVisible());
    if (variant === "modal") {
      await page.locator("dialog").evaluate(dialog => dialog.showModal());
      await frame.locator('[data-kd-fixture="target"]').waitFor({state:"hidden",timeout:4500});
    }
    if (variant === "plain") {
      await mode("off");
      await frame.locator('[data-kd-fixture="target"]').waitFor({state:"visible",timeout:4500});
      await mode("auto");
      await frame.locator('[data-kd-fixture="target"]').waitFor({state:"hidden",timeout:4500});
    }
    if (variant === "embedded") {
      await page.goto(base.replace("kd-fixture.test","localhost") + "/embed");
      await page.waitForTimeout(450);
      assert.ok(await page.frameLocator("iframe").locator('[data-kd-fixture="target"]').isVisible());
      await page.goto(base + "/embed");
      await page.frameLocator("iframe").locator('[data-kd-fixture="target"]').waitFor({state:"hidden",timeout:4500});
    }
    await removeRule();
    if (variant === "button" || variant === "modal") await page.reload();
    await frame.locator('[data-kd-fixture="target"]').waitFor({state:"visible",timeout:4500});
    console.log("PASS pick, match, scope, remove",variant);
  }
  const counts=await worker.evaluate(async()=>(await chrome.storage.session.get("counts")).counts);
  assert.ok(counts.closed >= 8, JSON.stringify(counts));
  assert.ok(counts.closed <= counts.detected, JSON.stringify(counts));
  console.log("PASS picked counters", JSON.stringify(counts));
} finally {
  await context.close();
  await new Promise(done=>server.close(done));
  await rm(temp,{recursive:true,force:true});
}
