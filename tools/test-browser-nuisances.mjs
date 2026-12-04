import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {mkdtemp, rm} from "node:fs/promises";
import {join} from "node:path";
import {tmpdir} from "node:os";
import {chromium} from "playwright-core";

const archive = process.argv[2];
if (!archive) throw Error("Pass the extension ZIP path");
const tmp = await mkdtemp(join(tmpdir(), "kd-browser-nuisances-"));
const dir = join(tmp, "extension");
execFileSync("unzip", ["-q", archive, "-d", dir]);
let context;
try {
  context = await chromium.launchPersistentContext(join(tmp,"profile"), {
    executablePath: process.env.KD_CHROMIUM || chromium.executablePath(), chromiumSandbox:true, headless:true,
    viewport:{width:1280,height:900}, ignoreDefaultArgs:["--disable-extensions"],
    args:["--disable-extensions-except="+dir, "--load-extension="+dir]
  });
  const page = context.pages()[0];
  const worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker");
  const settings = values => worker.evaluate(values=>chrome.storage.local.set(values),values);
  let fixture;
  await page.route("**/kd-replay/**", r => r.fulfill({contentType:"text/html;charset=utf-8",body:fixture}));
  const chromeCard = (decline, download, extra="", heading="选择 Chrome，Google 一手打造的浏览器") =>
    `<div id="target"><h3>${heading}</h3><p>试用又快又安全且可自动更新的浏览器</p><div><button id="dismiss">${decline}</button>
      <button id="download">${download}</button></div><p>下载 Chrome 即表示您同意接受 Google 服务条款</p>
      <label><input type="checkbox" id="stats" checked>将使用情况统计信息和崩溃报告自动发送给 Google</label>${extra}</div>`;
  const examples = [
    ["Google screenshot","www.google.com","appPromotion",chromeCard("不使用 Chrome","下载 Chrome"),"dismiss"],
    ["Google English","www.google.co.uk","appPromotion",chromeCard("No thanks","Download Chrome","","Choose Chrome, the browser built by Google"),"dismiss"],
    ["Google Taiwan","www.google.com.tw","appPromotion",chromeCard("不使用 Chrome","下載 Chrome"),"dismiss"],
    ["Google Deutsch","www.google.de","appPromotion",chromeCard("Nein, danke","Chrome herunterladen"),"dismiss"],
    ["Google Français","www.google.fr","appPromotion",chromeCard("Non merci","Télécharger Chrome"),"dismiss"],
    ["Google 日本語","www.google.co.jp","appPromotion",chromeCard("Chrome を使用しない","Chrome をダウンロード"),"dismiss"],
    ["Google: no decline","www.google.com","appPromotion",chromeCard("More","下载 Chrome"),"keep"],
    ["Google: account form","www.google.com","appPromotion",chromeCard("不使用 Chrome","下载 Chrome","<form><input type=password></form>"),"keep"],
    ["Google: unrelated site","example.org","appPromotion",chromeCard("不使用 Chrome","下载 Chrome"),"keep"],
    ["Glossier carousel","www.glossier.com","marketing",'<div class="promo-bar__carousel-slide"><span id="target" class="promo-bar__text">Get a free Rêve Travel Spray with your qualifying order!</span></div><button id="nav">Next Slide</button>',"hide"],
    ["Glossier noncommercial slide","www.glossier.com","marketing",'<div class="promo-bar__carousel-slide"><span id="target" class="promo-bar__text">Store opening hours</span></div>',"keep"],
    ["Dribbble campaign","dribbble.com","marketing",'<div id="target" class="announcements__item">Get 20% off your first payment for design and development services on Dribbble. Use code WELCOME20 <a href="/kd-replay/no" id="cta">Get Started</a></div>',"hide"],
    ["Actual checkout","dribbble.com","marketing",'<form><div id="target" class="announcements__item">Get 20% off your first payment. <input type=text>Payment method</div></form>',"keep"],
    ["DeviantArt signup invitation","www.deviantart.com","accountInvitation",'<aside id="target" style="position:fixed;bottom:0">Join the world’s largest art community. We use cookies to remember your site settings. <a href="/kd-replay/login">Log In</a><button>Join</button></aside>',"hide"],
    ["DeviantArt real login","www.deviantart.com","accountInvitation",'<aside id="target" style="position:fixed;bottom:0">Join the world’s largest art community. <a href="/kd-replay/login">Log In</a><button>Join</button><form><input type=password></form></aside>',"keep"],
    ["Bilibili invitation","www.bilibili.com","accountInvitation",'<div id="target" class="v-popover" style="position:absolute"><div class="login-panel-popover">登录后你可以: 免费看高清视频 多端同步播放记录<div class="login-btn">立即登录</div><div class="register-tip">首次使用？点我注册</div></div></div>',"hide"],
    ["Decathlon country","www.decathlon.com","regionSuggestion",'<div id="target" class="spicegems_cr_modal">Looks like you\'re outside the U.S. For the best shopping experience, we recommend browsing your local Decathlon site. <a href="javascript:void(0)">Select Your Country</a> <a href="javascript:void(0)" id="dismiss">Stay on U.S. Site</a></div>',"dismiss"],
    ["Under Armour campaign","www.underarmour.com","marketing",'<div id="target" class="header-promo-banner">GET 30-50% OFF SITEWIDE with code CYBER <a href="/kd-replay/sale" aria-label="Category Search Link"></a></div>',"hide"],
    ["Guggenheim dismissible image backdrop","www.guggenheim.org","marketing",'<div id="target" class="pum-overlay pum-click-to-close" style="position:fixed;inset:0"><div class="gugg-popup-image" style="margin:100px"><a href="/kd-replay/promo" class="gugg-popup-link"><img alt="Exhibition" width="240" height="100"></a></div></div>',"backdrop"],
    ["Guggenheim linked image without backdrop dismissal","www.guggenheim.org","marketing",'<div id="target" class="pum-overlay" style="position:fixed;inset:0"><div class="gugg-popup-image"><a href="/kd-replay/promo" class="gugg-popup-link"><img alt="Exhibition"></a></div></div>',"keep"],
    ["King Arthur utility navigation","www.kingarthurbaking.com","marketing",'<div class="block-kab-promo-banner-block"><div id="target" class="promo-banner__content"><a href="/kd-replay/sale">FREE SHIPPING ON $75+ ORDERS — PLUS UP TO 70% OFF</a></div><nav><a id="nav" href="#locations">Our Locations</a><a href="#rewards">Baker’s Rewards</a></nav></div>',"hide"]
  ];
  for (const [name,host,id,html,expected] of examples) {
    fixture = `<!DOCTYPE html><meta charset=utf-8><style>body{min-height:120vh;font:18px system-ui} #target{padding:12px;background:white}button,a{padding:4px}aside{min-width:200px} </style>`+
      '<main id="page"><a href="#search">Search</a></main>'+html+
      `<script>window.clicks=[];window.checkboxChanges=0;document.addEventListener("change",()=>window.checkboxChanges++);document.addEventListener("click",e=>{window.clicks.push(e.target.id);if(e.target.id==="dismiss"||e.target.matches(".pum-click-to-close")){e.preventDefault();document.getElementById("target").hidden=true;}});</script>`;
    await settings({mode:"auto",["category:"+id]:false});
    await page.goto("https://"+host+"/kd-replay/"+encodeURIComponent(name),{waitUntil:"domcontentloaded"});
    const target=page.locator("#target");
    await page.waitForTimeout(180);
    assert.ok(await target.isVisible(),name+" should remain while its category is off");
    await settings({["category:"+id]:true});
    if(expected==="keep") {await page.waitForTimeout(420);assert.ok(await target.isVisible(),name);}
    else await target.waitFor({state:"hidden",timeout:5000});
    assert.deepEqual(await page.evaluate(()=>window.clicks),expected==="dismiss"?["dismiss"]:expected==="backdrop"?["target"]:[],name);
    assert.equal(await page.evaluate(()=>window.checkboxChanges),0,name);
    if(await page.locator("#stats").count()) assert.ok(await page.locator("#stats").isChecked(),name);
    if(await page.locator("#nav").count()) assert.ok(await page.locator("#nav").isVisible(),name+" keeps its controls");
    if (expected==="hide") {await settings({["category:"+id]:false});await target.waitFor({state:"visible",timeout:3000});}
    console.log("PASS",name);
  }
} finally {await context?.close();await rm(tmp,{recursive:true,force:true});}
