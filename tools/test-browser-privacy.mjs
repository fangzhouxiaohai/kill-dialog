import { chromium } from "playwright-core";
import { execFileSync } from "node:child_process";
import { appendFile, mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
const sites = [
  ["www.theguardian.com/international", ".message-container", "your choice"],
  ["www.canva.com", "[role=dialog],[aria-modal=true]", "first, cookies"],
  ["www.nature.com", ".cc-banner", "your privacy"],
  ["www.amtrak.com", "#onetrust-banner-sdk", "cookies"],
  ["soundcloud.com", "#onetrust-banner-sdk", "your vibe"],
  ["www.archdaily.com", ".kth-toast", "cookie policy"],
  ["www.louvre.fr/en", '[class*="Cookies_CookiesPopin"]', "cookies"],
  ["www.decathlon.com", ".shopify-pc__banner", "cookie consent"],
  ["www.guggenheim.org", ".guggen-consent", "cookies"],
  ["ubuntu.com", ".p-modal__dialog", "tracker settings"],
  ["go.dev", ".Cookie-notice", "uses cookies"],
  ["www.nationalgallery.org.uk", "#CybotCookiebotDialog", "your data"],
  ["www.royalparks.org.uk", "#onetrust-banner-sdk,[role=dialog]", "your privacy"]
];
const [zip, report, ...filter] = process.argv.slice(2);
const targets = filter.length ? sites.filter(([site]) => filter.some(key => site.includes(key))) : sites;
const temp = await mkdtemp(join(tmpdir(), "kd-consent-review-"));
const ext = join(temp, "extension");
execFileSync("unzip", ["-q", resolve(zip), "-d", ext]);
function describe(el) {
  const describeNode = n => n ? [n.tagName, n.id, String(n.className).slice(0,90)].filter(Boolean).join(".") : "";
  const inView = n => n && n.checkVisibility({opacityProperty:true,visibilityProperty:true}) && n.getBoundingClientRect().width>0;
  const r=el.getBoundingClientRect();
  const outside=[];
  for(const [x,y] of [[25,25],[innerWidth/2,40],[innerWidth/2,innerHeight/2],[innerWidth-20,innerHeight-20]]) {
    if(x>r.left && x<r.right && y>r.top && y<r.bottom) continue;
    outside.push(describeNode(document.elementFromPoint(x,y)));
  }
  const ancestors=[];for(let n=el;n&&ancestors.length<8;n=n.parentElement) {
    const style=getComputedStyle(n), b=n.getBoundingClientRect();
    ancestors.push([describeNode(n),style.position,style.overflowY,style.pointerEvents,Math.round(b.width),Math.round(b.height)]);
  }
  const choice=el.querySelectorAll("button,a,[role=button]");
  const selectors='dialog:modal, [inert], main[aria-hidden=true], .onetrust-pc-dark-filter, [class*=backdrop i], [class*=scrim i]';
  return {visible:inView(el),rect:[r.x,r.y,r.width,r.height].map(Math.round),text:el.innerText?.trim().slice(0,160),
    buttons:[...choice].filter(inView).map(n=>n.getAttribute("aria-label")||n.innerText).slice(0,14),
    inputs:[...el.querySelectorAll("input,select,textarea,[role=switch]")].filter(inView).map(describeNode),
    landmarks:[...el.querySelectorAll("main,nav,header,[role=main],[role=navigation]")].map(describeNode),
    guards:[...document.querySelectorAll(selectors)].filter(inView).map(describeNode).slice(0,12),
    modal:el.matches("dialog:modal"),overflow:[getComputedStyle(document.documentElement).overflowY,getComputedStyle(document.body).overflowY],
    outside,ancestors};
}
let i=0;
async function inspect(context, worker, [site,selector,phrase]) {
  const page=await context.newPage(); const row={site};
  const mode=m=>worker.evaluate(mode=>chrome.storage.local.set({mode}),m);
  try {
    await mode("shadow");
    row.http=(await page.goto("https://"+site,{waitUntil:"commit",timeout:16000}))?.status();
    let found,frame;
    const end=Date.now()+14000;
    while(!found&&Date.now()<end) {
      for(const f of page.frames()) {
        try {
          const target=f.locator(selector).filter({hasText:new RegExp(phrase,"i")}).first();
          if(await target.isVisible()){found=await target.elementHandle();frame=f;break;}
        }catch{}
      }
      if(!found) await page.waitForTimeout(240);
    }
    if(!found){row.status="unobserved";row.title=await page.title();return row}
    await page.waitForTimeout(550);
    row.frame=new URL(frame.url()).hostname;
    if(frame!==page.mainFrame())row.frameOwner=await (await frame.frameElement()).evaluate(e=>({title:e.title,rect:e.getBoundingClientRect().toJSON(),cls:e.className}));
    row.before=await found.evaluate(describe);
    await found.evaluate(e=>{
      window.__kdPurposeState = () => Object.fromEntries(document.cookie.split("; ").flatMap(pair => {
        const split=pair.indexOf("="), key=pair.slice(0,split), value=pair.slice(split+1);
        if (key==="OptanonConsent") return [[key,new URLSearchParams(value).get("groups")]];
        if (/^(?:euconsent(?:-v2)?|CookieConsent|_sp_v1_consent|cookieconsent_status|cc_cookie|_cmp_(?:a|s)|ccpa-consent)$/i.test(key)) return [[key,value]];
        return [];
      }).sort(([a],[b])=>a.localeCompare(b)));
      window.__kdOriginalPurposeState = JSON.stringify(window.__kdPurposeState());
      window.__kdVerifiedConsentClicks=[];e.addEventListener("click",ev=>window.__kdVerifiedConsentClicks.push(ev.target.closest("button,a,[role=button]")?.innerText||ev.target.tagName),true)});
    await mode("auto");await page.waitForTimeout(1400);
    row.hidden=!(await found.isVisible())||Boolean(frame.parentFrame()&&!(await (await frame.frameElement()).isVisible()));
    row.clicks=await frame.evaluate(()=>window.__kdVerifiedConsentClicks);
    row.unchangedPurposeCookies=await frame.evaluate(()=>JSON.stringify(window.__kdPurposeState())===window.__kdOriginalPurposeState);
    row.status=row.hidden?"hidden":"retained";
    if(row.hidden){
      row.hit=await page.evaluate(([x,y,width,height])=>{const n=document.elementFromPoint(Math.max(0,Math.min(innerWidth-1,x+width/2)),Math.max(0,Math.min(innerHeight-1,y+height/2)));return n?.tagName+"."+String(n?.id||n?.className).slice(0,100)}, row.frameOwner ? [row.frameOwner.rect.x,row.frameOwner.rect.y,row.frameOwner.rect.width,row.frameOwner.rect.height] : row.before.rect);
      const y=await page.evaluate(()=>scrollY);
      await page.mouse.move(70,100);await page.mouse.wheel(0,160);await page.waitForTimeout(240);
      row.scroll=await page.evaluate(()=>scrollY)-y;
      await mode("off");await page.waitForTimeout(340);
      row.restored=await found.isVisible()&&(!frame.parentFrame()||await (await frame.frameElement()).isVisible());
    }
  }catch(e){row.error=String(e).split("\n")[0];}
  finally{await page.close().catch(()=>{});}
  return row;
}
async function testManualPreferences(context, worker) {
  const page = await context.newPage();
  try {
    await worker.evaluate(() => chrome.storage.local.set({mode:"auto"}));
    await page.route("http://kd-privacy-test.invalid/", route => route.fulfill({
      contentType:"text/html", body:`<main><button id="settings">Cookie settings</button></main>
      <div id="onetrust-banner-sdk" style="position:fixed;bottom:0;width:400px;background:white">
        We use cookies. <button>Accept all</button><button>Manage preferences</button></div>
      <dialog><label><input type="checkbox">Analytics</label></dialog>
      <script>document.querySelector("#settings").onclick=()=>document.querySelector("dialog").showModal()</script>`
    }));
    await page.goto("http://kd-privacy-test.invalid/");
    const banner = page.locator("#onetrust-banner-sdk");
    await banner.waitFor({state:"hidden",timeout:4500});
    await page.getByRole("button",{name:"Cookie settings"}).click();
    await page.locator("dialog:modal").waitFor({timeout:3500});
    await banner.waitFor({state:"visible",timeout:3500});
    if (await page.locator("input").isChecked()) throw new Error("Analytics preference changed");
    console.log("PASS manually opened privacy settings");
  } finally { await page.close(); }
}
async function run(index) {
  const context=await chromium.launchPersistentContext(join(temp,"profile-"+index),{executablePath:process.env.KD_CHROMIUM,viewport:{width:1280,height:900},locale:"en-US",args:["--disable-extensions-except="+ext,"--load-extension="+ext]});
  try{const worker=context.serviceWorkers()[0]||await context.waitForEvent("serviceworker");
    if (index===0) await testManualPreferences(context, worker);
    while(i<targets.length){const row=await inspect(context, worker,targets[i++]);await appendFile(report,JSON.stringify(row)+"\n");console.log(row.site,row.status||row.error);}
  }finally{await context.close();}
}
try{await Promise.all(Array.from({length:Math.min(targets.length,Number(process.env.KD_PRIVACY_WORKERS||1),2)},(_,index)=>run(index)));}
finally{await rm(temp,{recursive:true,force:true});}
