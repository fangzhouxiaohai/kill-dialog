import { readFile, mkdtemp, rm, appendFile, writeFile } from "node:fs/promises";
import { execFileSync } from "node:child_process";
import { join, resolve } from "node:path";
import { tmpdir } from "node:os";
import { createHash } from "node:crypto";
import { chromium } from "playwright-core";

const [archive, resultFile, siteFile = new URL("./audit-sites.json", import.meta.url)] = process.argv.slice(2);
if (!archive || !resultFile) throw new Error("Usage: node audit-sites.mjs extension.zip observations.jsonl [site-list.json]");
const groups = JSON.parse(await readFile(siteFile, "utf8"));
const sites = Object.entries(groups).flatMap(([group, urls]) => urls.map(site => ({ group, site })));
if (new Set(sites.map(s => new URL("https://" + s.site).hostname)).size !== sites.length) throw Error("Duplicate sites");
if (!Number.isInteger(Number(process.env.KD_AUDIT_WORKERS || 2)) || Number(process.env.KD_AUDIT_WORKERS || 2) < 1)
  throw Error("KD_AUDIT_WORKERS must be a positive integer");
await writeFile(resultFile, "", {flag:"wx"});
const digest = createHash("sha256").update(await readFile(archive)).digest("hex");
const temp = await mkdtemp(join(tmpdir(), "kd-site-audit-"));
const extension = join(temp, "extension");
execFileSync("unzip", ["-q", resolve(archive), "-d", extension]);
const concurrency = Number(process.env.KD_AUDIT_WORKERS || 2);
let next = 0;

// This observer uses page DOM and geometry. It does not import the extension's policy or invoke site buttons.
function observePanels() {
  const text = el => (el.innerText || el.getAttribute("aria-label") || "").trim().replace(/\s+/g, " ");
  const visible = el => {
    if (!el.isConnected || !el.checkVisibility({ opacityProperty:true, visibilityProperty:true })) return false;
    const r = el.getBoundingClientRect();
    return r.width >= 4 && r.height >= 4 && r.right > 0 && r.bottom > 0 && r.left < innerWidth && r.top < innerHeight;
  };
  const purpose = /cookies?|privacy choices|we value your privacy|consent|newsletter|email updates|subscribe|discount|special offer|limited.time|% off|promo code|install (?:our|the) app|open in (?:the )?app|mobile app|take (?:a |our )?tour|getting started|what.s new|quick.start|rate your|your feedback|notifications|send you updates|help you|chat with|welcome to|your location|your country|shipping to|region|language preference|translate|privacy settings|datenschutz|zustimmen|confidentialité|隐私|订阅|广告|打开.{0,4}(?:app|客户端)|拒绝|立即登录|专属优惠|客服|通知|言語/i;
  const interactive = 'button,[role=button],input[type=button],input[type=submit],a[href]';
  const roots = [document];
  // These two bars combine promotions with ordinary navigation. Follow the
  // original promotional copy and also check the adjacent controls after the run.
  const mixedBars = {
    "www.glossier.com": ["#promoBar,.promo-bar", ".promo-bar__text", /free|gift|limited time|offer|sale|shipping/i],
    "www.kingarthurbaking.com": ["#block-kaf-nextgenweb-promobanner,.block-kab-promo-banner-block", ".promo-banner__content", /shipping|orders|off|sale/i]
  };
  const hits = [];
  for (const root of roots) {
    const nodes = [...root.querySelectorAll("*")].slice(0, 20000);
    for (const el of nodes) {
      if (el.shadowRoot) roots.push(el.shadowRoot);
      if (!(el instanceof HTMLElement) || el.matches("html,body,main,section[role=main],nav,a,button,header,footer,svg,[role=navigation]")) continue;
      const cls = el.id + " " + el.className;
      const dialog = el.matches("dialog[open],[role=dialog],[role=alertdialog],[aria-modal=true],[popover]:popover-open");
      const style = getComputedStyle(el);
      const floating = ["fixed","sticky"].includes(style.position);
      const marker = /(?:banner|popup|modal|overlay|toast|interstitial|cookie|privacy|consent|onetrust|newsletter|announcement|invitation|coachmark|popover|dialog)/i.test(cls);
      if (!dialog && !floating && !(marker && (style.position === "absolute" || /(?:announcement|promo)[-_]banner|top-banner/i.test(cls)))) continue;
      if (!visible(el) || el.querySelector("main,[role=main]")) continue;
      const r = el.getBoundingClientRect();
      if (r.width < 85 || r.height < 23) continue;
      const label = text(el);
      if (label.length < 5 || label.length > 6000) continue;
      const controls = [...el.querySelectorAll(interactive)].filter(visible).slice(0,24).map(b =>
        (b.getAttribute("aria-label") || b.getAttribute("title") || b.innerText || "").trim().replace(/\s+/g," ").slice(0,70));
      if (!dialog && !purpose.test(label) && !controls.some(b=>/close (?:banner|ad)|关闭广告/i.test(b))) continue;
      if (!dialog && !marker && (!controls.length || el.querySelector("nav,[role=navigation]"))) continue;
      const mixed = mixedBars[location.hostname];
      let copy, adjacent;
      if (mixed && el.matches(mixed[0])) {
        copy = [...el.querySelectorAll(mixed[1])].filter(node => visible(node) && mixed[2].test(text(node)));
        adjacent = [...el.querySelectorAll(interactive)].filter(node => visible(node) &&
          !copy.some(message => message.contains(node) || node.contains(message)));
      }
      hits.push({el,dialog,label:label.slice(0,160),controls:controls.filter(Boolean).slice(0,10),cls:cls.trim().slice(0,90),
        rect:[r.x,r.y,r.width,r.height].map(Math.round),clicked:[],copy,adjacent});
    }
  }
  // Prefer a named dialog, otherwise prefer the outermost matching wrapper for the same notice.
  hits.sort((a,b)=>Number(b.dialog)-Number(a.dialog));
  const targets = [];
  for (const candidate of hits) {
    if (targets.some(other=>other.el.contains(candidate.el) || candidate.el.contains(other.el))) continue;
    candidate.el.addEventListener("click",event=>{
      const button=event.target.closest?.(interactive);
      if (button && candidate.clicked.length < 3)
        candidate.clicked.push((button.getAttribute("aria-label") || button.innerText || "").trim().slice(0,55));
    },true);
    targets.push(candidate);
    if (targets.length >= 12) break;
  }
  const locallyHidden = el => {
    for (let n=el; n; n=n.parentElement || n.getRootNode().host) {
      if (n.style?.getPropertyValue("display")==="none" && n.style.getPropertyPriority("display")==="important") return true;
    }
    return false;
  };
  return {before:targets.map(({el,clicked,copy,adjacent,...record})=>record),
    after:()=>targets.map(t=>{
      const result = {gone:!t.el.isConnected || !t.el.checkVisibility({opacityProperty:true,visibilityProperty:true}),
        localHide:locallyHidden(t.el),clicked:t.clicked};
      if (t.copy?.length && t.adjacent?.length) {
        result.promotionOnly = t.copy.every(node => !visible(node) && locallyHidden(node));
        result.adjacentRetained = t.adjacent.every(visible);
      }
      return result;
    })};
}

async function inspect(page, worker, row) {
  await worker.evaluate(async()=>{
    await chrome.storage.local.set({mode:"shadow"});
    await chrome.storage.session.remove("counts");
  });
  let response;
  for (let attempt=0;;attempt++) {
    try {
      response = await page.goto("https://"+row.site,{waitUntil:"commit",timeout:18000});
      break;
    } catch (error) {
      if (attempt>=2 || !/ERR_INTERNET_DISCONNECTED|ERR_NETWORK_CHANGED/.test(String(error))) throw error;
      await page.waitForTimeout(3500*(attempt+1));
    }
  }
  row.http = response?.status();
  if (!row.http || row.http >= 400) { row.blocked = true; return; }
  await page.waitForLoadState("domcontentloaded",{timeout:6500}).catch(()=>{});
  await page.waitForTimeout(4300);
  row.title = (await page.title()).slice(0,110);
  row.blocked = /just a moment|access denied|verify you are human|attention required|robot check|页面暂时无法|checking your browser/i.test(row.title);
  if (row.blocked) return;
  const handles=[];
  row.panels=[];
  async function capture() {
    for (const frame of page.frames().slice(0,25)) {
      let owner;
      try {
        if (frame.parentFrame()) {
          owner=await frame.frameElement();
          const box=await owner.boundingBox();
          if (!box || box.width<85 || box.height<23 || box.x>1280 || box.y>900 || box.x+box.width<0 || box.y+box.height<0) {
            await owner.dispose(); continue;
          }
        }
        const handle=await frame.evaluateHandle(observePanels);
        const before=await handle.evaluate(value=>value.before);
        const observed=before.map(item=>({...item, frame:frame===page.mainFrame()?"top":new URL(frame.url()).hostname}));
        if (!observed.length) {await handle.dispose();await owner?.dispose();continue;}
        row.panels.push(...observed);handles.push({handle,observed,owner});
      } catch { await owner?.dispose().catch(()=>{});row.inaccessibleFrames=(row.inaccessibleFrames || 0)+1; }
    }
  }
  await capture();
  if (row.panels.length === 0) {
    row.scrolled = await page.evaluate(() => {
      const top=scrollY;
      scrollBy({top:Math.min(innerHeight*0.8,700),behavior:"instant"});
      return scrollY > top;
    });
    if (row.scrolled) {
      await page.waitForTimeout(1600);
      await capture();
    }
  }
  await worker.evaluate(()=>chrome.storage.local.set({mode:"auto"}));
  await page.waitForTimeout(2400);
  for (const {handle,observed,owner} of handles) {
    try {const after=await handle.evaluate(value=>value.after());observed.forEach((r,i)=>Object.assign(r,after[i]));}
    catch {observed.forEach(r=>{r.lostFrame=true;});}
    if (owner) {
      const enclosing=await owner.evaluate(el=>{
        const gone=!el.isConnected || !el.checkVisibility({opacityProperty:true,visibilityProperty:true});
        let localHide=false;
        for(let node=el;node;node=node.parentElement || node.getRootNode().host) {
          if(node.style?.getPropertyValue("display")==="none" && node.style.getPropertyPriority("display")==="important") localHide=true;
        }
        return {gone,localHide};
      }).catch(()=>null);
      if (enclosing?.gone) for (const panel of observed) {
        panel.gone=true;
        panel.localHide=panel.localHide || enclosing.localHide;
      }
      await owner.dispose().catch(()=>{});
    }
    await handle.dispose().catch(()=>{});
  }
  row.counts=await worker.evaluate(async()=>(await chrome.storage.session.get("counts")).counts || {});
}

async function worker(index) {
  const context=await chromium.launchPersistentContext(join(temp,"profile-"+index),{
    executablePath:process.env.KD_CHROMIUM,headless:true,chromiumSandbox:true, viewport:{width:1280,height:900},locale:"en-US",
    ignoreDefaultArgs:["--disable-extensions"],args:["--disable-extensions-except="+extension,"--load-extension="+extension,"--mute-audio"]});
  try {
    const sw=context.serviceWorkers()[0] || await context.waitForEvent("serviceworker",{timeout:12000});
    while(next<sites.length) {
      const row={...sites[next++],archiveSHA256:digest,started:new Date().toISOString()};
      const page=await context.newPage();
      try {await inspect(page,sw,row);} catch(e) {row.error=String(e).split("\n")[0].slice(0,180);}
      finally {await page.close().catch(()=>{});}
      await appendFile(resultFile,JSON.stringify(row)+"\n");
    }
  } finally {await context.close();}
}
try {
  const jobs = await Promise.allSettled(Array.from({length:concurrency},(_,i)=>worker(i)));
  const failures = jobs.filter(job=>job.status==="rejected");
  if (failures.length) throw new AggregateError(failures.map(job=>job.reason),"Audit worker failed");
}
finally {await rm(temp,{recursive:true,force:true});}
