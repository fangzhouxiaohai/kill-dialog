import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createServer } from "node:http";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";

const cases = [
  ["special", "限时特惠 · 立即领取", "关闭"],
  ["offer", "Save today with a limited-time offer", "Dismiss"],
  ["coupon", "Apply this coupon", "No thanks"],
  ["membership", "开通会员，解锁全部功能", "稍后再说"],
  ["pro", "Upgrade to Pro", "Not now"],
  ["download", "下载 APP，体验更多功能", "×"],
  ["app", "Open in the app", "Close banner"],
  ["customer", "在线客服，需要我帮您吗？", "关闭客服"],
  ["chat", "We're online. Chat with us.", "Close chat"],
  ["tour", "新手引导 第 2 步", "跳过引导"],
  ["coach", "Get to know your workspace with a product tour", "Skip tour"],
  ["help", "Quick-start guide", "Got it"],
  ["update", "What's new in this version", "Close dialog"],
  ["update-zh", "新功能介绍", "我知道了"],
  ["tutorial", "使用教程", "跳过教程"],
  ["walkthrough", "Step 2 of 5", "Skip intro"],
  ["notifications", "Enable notifications", "Maybe later"],
  ["survey", "Take our survey", "No, thanks"],
  ["rating", "邀请评价", "暂不"],
  ["toast", "What’s new", "Dismiss", "toast"],
  ["drawer", "在线咨询", "关闭面板", "drawer"],
  ["generated-class", "快速入门", "关闭教程", "opaque"],
  ["popover", "快速入门", "关闭教程", "popover"],
  ["shadow", "Tutorial", "Skip tutorial", "shadow"],
  ["frame", "Free trial", "Close popup", "frame"],
  ["sdk-tour", "Click here to explore your workspace", "Skip", "tour-sdk"],
  ["feature-banner", "Introducing the latest collection", "Close banner", "announcement"],
  ["newsletter-promo", "Join our newsletter for a limited-time offer", "No, thank you"],
  ["newsletter-zh", "订阅我们的电子报", "暂时不用"],
  ["account-invite", "Sign in to save your favorites", "Close"],
  ["account-password", "Sign in to save your favorites. Enter your password", "Close", "dialog", false],
  ["account-form", "Sign in to save your favorites", "Close", "form", false],
  ["region", "Switch to your local store", "Not now"],
  ["travel-offer", "Get $25 SGD off your getaway. Log in to claim offer", "Close"],
  ["travel-form", "Get $25 SGD off your getaway. Log in to claim offer", "Close", "form", false],
  ["fundraiser", "Give now and DOUBLE your impact. Donate", "Close"],
  ["regional-shop", "Are you on the right local shop site? Please select the location you would like for us to ship to.", "Close Dialog"],
  ["shipping-region", "Where are we shipping to?", "Close", "region-screen"],
  ["membership-invitation", "Sign in, save money. Sign in to save 10% or more with a free membership", "Dismiss sign-in info."],
  ["membership-protected", "Sign in, save money. Enter your password", "Dismiss sign-in info.", "dialog", false],
  ["membership-form", "Sign in, save money", "Dismiss sign-in info.", "focused", false],
  ["region-zh", "选择您的国家或地区", "关闭"],
  ["rate-new", "Share your feedback", "Close"],
  ["push-new", "Enable browser notifications", "No thanks"],
  ["app-new", "Continue in our app", "Close window"],
  ["ad-new", "Advertisement", "Close ad"],
  ["combined-word", "Volume wholesale order", "Close", "dialog", false],
  ["ordinary", "Project settings", "Close", "dialog", false],
  ["inline", "Product tour", "Skip tour", "inline", false],
  ["privacy", "We use cookies. Free trial", "Close", "dialog", false],
  ["save", "What’s new? Save changes before closing", "Cancel", "dialog", false],
  ["payment", "Coupon at checkout", "Close", "dialog", false],
  ["permission", "Enable notifications to allow this app to access your microphone", "Close", "dialog", false],
  ["account", "Tutorial: Sign in to continue", "Close", "dialog", false],
  ["update-box", "新功能介绍", "Close account permanently", "dialog", false],
  ["form", "Product tour", "Skip tour", "form", false],
  ["focused", "Product tour", "Skip tour", "focused", false],
  ["interactive", "Product tour", "Skip tour", "interactive", false],
  ["primary", "Product tour", "Next", "dialog", false],
  ["shadow-lock", "Product tour: Enter your password", "Close", "shadow", false],
  ["file-delete", "教程更新：是否保存更改？", "关闭", "dialog", false],
];
const fixture = ([id, text, label, kind = "dialog"]) => {
  const attrs = ["shadow", "frame", "focused", "form", "interactive"].includes(kind) ? "dialog" : kind;
  const root = attrs === "popover"
    ? '<div id="test" popover style="width:300px">'
    : attrs === "region-screen" ? '<div id="test" style="position:fixed;inset:0;background:white">'
    : attrs === "tour-sdk" ? '<div id="test" class="shepherd-element" style="position:absolute">'
    : attrs === "announcement" ? '<div id="test" class="top-banner">'
    : attrs === "opaque" ? '<div id="test" class="j9KqM">' : ["toast", "drawer"].includes(attrs)
      ? `<div id="test" class="${attrs}" style="position:fixed; bottom:20px; right:24px; background:white;padding:24px">`
      : attrs === "inline" ? '<div id="test">' : '<div id="test" role="dialog">';
  const close = '<button id="close"></button>';
  const block = root + '<h2>' + text + '</h2>' +
    (kind === "form" ? '<form>' + close + '</form>' : close) +
    (kind === "focused" ? '<input autofocus>' : '') + '</div>';
  const body = kind === "shadow" ? '<div id="host"></div>' : kind === "interactive" ? '<button id="start">Open</button>' : block;
  return `<!doctype html><meta charset="utf-8"><style>body{margin:40px} .j9KqM{position:fixed;bottom:20px;right:24px;background:white;padding:24px} [role=dialog]{position:fixed;inset:60px auto auto 60px;background:#eee;padding:20px;width:420px}</style>
    <h1 id="sentinel">Page content</h1>${body}
    <script>
      let scope = document;
      function connect() {
        const control = scope.querySelector("#close");
        control.textContent = ${JSON.stringify(label)};
        control.addEventListener("click", event => {
          event.preventDefault();
          document.body.dataset.closed = "yes";
          scope.querySelector("#test").remove();
        });
        if (${kind === "popover"}) scope.querySelector("#test").showPopover();
      }
      if (${kind === "shadow"}) {
        scope = document.querySelector("#host").attachShadow({mode:"open"});
        scope.innerHTML = ${JSON.stringify(block)};
      }
      if (${kind === "interactive"}) document.querySelector("#start").onclick = () => {
        document.body.insertAdjacentHTML("beforeend", ${JSON.stringify(block)});
        connect();
      };
      else connect();
    </script>`;
};
const server = createServer((req, res) => {
  const [_, type, n] = req.url.split("/");
  const item = cases[Number(n)];
  res.setHeader("Content-Type", "text/html; charset=utf-8");
  if (type === "cookie") {
    const variant = n;
    const blocker = variant === "blocked" ? '<div class="backdrop"></div>' :
      variant === "invisible-wall" ? '<div style="position:fixed;inset:0"></div>' : "";
    const variants = {
      "allow-all": ["We use cookies and other tracking technologies.", "Allow all", "Cookie preferences"],
      "plural": ["This website uses cookies, pixel tags, and local storage.", "Allow all cookies", "Cookies settings"],
      "storage": ["You agree to the storing of cookies on your device.", "ACCEPT COOKIES", "Customize Settings"],
      "essential": ["Use of cookies. Cookies are small files placed on your device.", "Accept All Cookies", "Strictly Necessary Only"],
      "binary": ["Can we use cookies to improve your experience?", "Yes", "No"],
      "scoped-close": ["Your privacy choices.", "Privacy policy", "Close cookie banner"],
      "french": ["Ce site utilise des cookies.", "Accepter les cookies", "Refuser les cookies"],
      "german": ["Wir verwenden Cookies.", "Alle akzeptieren", "Alle ablehnen"],
      "japanese": ["このサイトではCookieを使用しています。", "すべて同意", "すべて拒否"]
    };
    const [copy, positive, other] = variants[variant] || ["We use cookies, including optional cookies.", "Accept", "Your privacy choices"];
    const preferences = variant === "preferences" ? '<label><input type="checkbox" />Analytics</label>' : "";
    res.end(`<!doctype html><meta charset="utf-8"><style>
      main { height:200vh } .backdrop { position:fixed; inset:0; background:#2228 }
      #notice { position:fixed; bottom:12px; left:12px; background:white; padding:24px }
      </style><main id="page">Page content</main>${blocker}<section id="notice">
      <div role="dialog"><p>${copy}</p>${preferences}
      <button>${positive}</button><button>${other}</button></div></section>
      <script>document.addEventListener("click", () => document.body.dataset.clicked = "yes");</script>`);
  } else if (type === "privacy-frame") {
    if (n === "host") res.end('<main>Main content</main><iframe title="Privacy" style="position:fixed;bottom:0;right:0;width:340px;height:140px" src="/privacy-frame/notice"></iframe>');
    else res.end('<style>*{box-sizing:border-box}body{margin:0}</style><div role="dialog" style="height:100vh">We use cookies.<button>Customize cookies</button><button>Accept all</button></div>');
  } else if (type === "teaser") {
    const kind = n === "offer" ? "promo-popup" : "feature-teaser";
    const text = n === "offer" ? "A limited-time offer just for you" : "What's new in your workspace";
    const extra = n === "form" ? "<input>" : n === "carousel" ? '<button>Next slide</button>' : "";
    const position = n === "inline" ? "static" : "fixed";
    const wall = n === "wall" ? '<aside style="position:fixed;inset:0"></aside>' : "";
    res.end(`<main>Workspace</main>${wall}<aside id="float" class="${kind}" style="position:${position};bottom:15px;right:15px;padding:30px;background:white">${text}${extra}</aside>`);
  } else if (type === "nested") {
    res.end(`<main>Article</main><div role="dialog" style="position:fixed;top:20px;left:20px"><p>Join our newsletter</p>
      <section class="promo-banner"><p>Limited-time offer</p><button onclick="this.closest('[role=dialog]').remove()">Close banner</button></section></div>`);
  } else if (type === "frame") {
    res.end(`<!doctype html><iframe style="width:800px;height:480px" src="http://localhost:${server.address().port}/case/${n}"></iframe>`);
  } else if (item) res.end(fixture(item));
  else res.end("Kill-Dialog");
});
await new Promise(done => server.listen(0, done));
const base = `http://127.0.0.1:${server.address().port}`;
const temp = await mkdtemp(join(tmpdir(), "kd-browser-"));
const extension = join(temp, "extension");
assert.equal(spawnSync("unzip", ["-q", process.argv[2], "-d", extension]).status, 0);
const context = await chromium.launchPersistentContext(join(temp, "profile"), {
  executablePath: process.env.KD_CHROMIUM, headless: true,
  args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`],
});
try {
  const page = context.pages()[0];
  await page.goto(base + "/case/0");
  await page.locator("body[data-closed=yes]").waitFor({ timeout: 3500 });
  console.log("PASS fresh install automatically closes");
  // Locate the unpacked extension through the Chromium registry, then operate its real popup.
  const registry = await context.newPage();
  await registry.goto("chrome://extensions/");
  const extensionID = await registry.locator("extensions-item").getAttribute("id", { timeout: 5000 });
  assert.ok(extensionID);
  const settings = await context.newPage();
  await settings.goto(`chrome-extension://${extensionID}/popup.html`);
  assert.equal(await settings.locator("select").inputValue(), "auto");
  await settings.locator("#counts").getByText("已识别 1 · 已关闭 1").waitFor();
  for (const saved of ["shadow", "off"]) {
    await settings.locator("select").selectOption(saved);
    await page.bringToFront();
    await page.reload();
    await page.waitForTimeout(420);
    assert.ok(await page.locator("#test").isVisible(), saved + " preference survives reload");
    console.log("PASS saved mode", saved);
  }
  await page.goto(base + "/blank/no-target");

  await settings.locator("select").selectOption("auto");
  await settings.close();
  await registry.close();
  const failures = [];
  let positives = 0, negatives = 0, closed = 0;
  for (const [index, item] of cases.entries()) {
    const [name, text, label, kind, expected = true] = item;
    try {
      await page.goto(base + (kind === "frame" ? "/frame/" : "/case/") + index);
      const target = kind === "frame" ? page.frameLocator("iframe").locator("body") : page.locator("body");
      if (kind === "interactive") await page.locator("#start").click();
      if (expected) {
        positives++;
        await target.locator(":scope[data-closed=yes]").waitFor({ timeout: 3500 });
        closed++;
      } else {
        negatives++;
        await page.waitForTimeout(kind === "interactive" ? 1150 : 320);
        assert.equal(await target.getAttribute("data-closed"), null);
      }
      assert.equal(await target.locator("#sentinel").count(), 1);
      console.log("PASS", name);
    } catch (error) {
      console.log("FAIL", name, error.message.split("\n")[0]);
      failures.push(name);
    }
  }
  const summary = await context.newPage();
  await summary.goto(`chrome-extension://${extensionID}/popup.html`);
  const totalClosed = 1 + closed; // Include the first-install check.
  await summary.locator("#counts").getByText(new RegExp("已关闭 " + totalClosed + " ·")).waitFor();
  const extCounts = await summary.evaluate(async () => (await chrome.storage.session.get("counts")).counts);
  assert.ok(extCounts.detected >= positives + 1, JSON.stringify(extCounts));
  assert.equal(extCounts.closed, totalClosed, JSON.stringify(extCounts));
  await summary.locator("select").selectOption("auto");
  await page.bringToFront();
  for (const variant of ["blocked", "invisible-wall", "preferences", "allow-all", "plural", "storage", "essential", "binary", "scoped-close", "french", "german", "japanese", "notice"]) {
    await page.goto(base + "/cookie/" + variant);
    const notice = page.locator("#notice");
    if (!["blocked","invisible-wall","preferences"].includes(variant)) {
      await notice.waitFor({ state: "hidden", timeout: 4000 });
      assert.ok(await page.locator("#page").isVisible());
      assert.equal(await page.locator("body").getAttribute("data-clicked"), null);
      await summary.locator("select").selectOption("off");
      await page.bringToFront();
      await notice.waitFor({ state: "visible", timeout: 4000 });
      if (variant !== "notice") await summary.locator("select").selectOption("auto");
    } else {
      await page.waitForTimeout(350);
      assert.ok(await notice.isVisible());
      assert.equal(await page.locator("body").getAttribute("data-clicked"), null);
    }
    console.log("PASS cookie", variant);
  }
  await summary.locator("select").selectOption("auto");
  const categoryCases = {
    cookieConsent: null, newsletterSignup: "newsletter-promo", regionSuggestion: "region", accountInvitation: "account-invite",
    notificationAsk: "push-new", appPromotion: "app-new", membershipUpsell: "membership",
    surveyFeedback: "rate-new", proactiveChat: "customer", onboardingTour: "tour", marketing: "ad-new",
  };
  assert.equal(await summary.locator("#categories input").count(), Object.keys(categoryCases).length);
  for (const [category, id] of Object.entries(categoryCases)) {
    const checkbox = summary.locator("#" + category);
    assert.ok(await checkbox.isChecked(), category + " defaults on");
    await checkbox.uncheck();
    await summary.reload();
    await checkbox.waitFor();
    await summary.waitForFunction(id => !document.getElementById(id).disabled && !document.getElementById(id).checked, category);
    await page.bringToFront();
    const index = cases.findIndex(item => item[0] === id);
    await page.goto(id ? base + "/case/" + index : base + "/cookie/notice");
    const panel = page.locator(id ? "#test" : "#notice");
    await page.waitForTimeout(450);
    assert.ok(await panel.isVisible(), category + " stays visible while disabled");
    await checkbox.check();
    await page.bringToFront();
    await panel.waitFor({state:"hidden",timeout:3500});
    if (!id) {
      await checkbox.uncheck();
      await page.bringToFront();
      await panel.waitFor({state:"visible",timeout:3500});
      assert.equal(await page.locator("body").getAttribute("data-clicked"), null);
      await checkbox.check();
      await page.bringToFront();
      await panel.waitFor({state:"hidden",timeout:3500});
    }
    console.log("PASS category persist, disable, enable", category);
  }
  // A nested generic promotion shares the close control with a newsletter.
  await summary.locator("#newsletterSignup").uncheck();
  await page.goto(base + "/nested/no-target");
  await page.waitForTimeout(450);
  assert.ok(await page.getByRole("dialog").isVisible(), "nested generic rule kept the disabled newsletter");
  await summary.locator("#marketing").uncheck();
  await summary.locator("#newsletterSignup").check();
  await page.bringToFront();
  await page.getByRole("dialog").waitFor({state:"hidden", timeout:3500});
  console.log("PASS nested category priority");
  await summary.locator("#marketing").check();
  for (const [example, category] of [["plain","onboardingTour"], ["offer","marketing"]]) {
    await page.goto(base + "/teaser/" + example);
    const target = page.locator("#float");
    await target.waitFor({state:"hidden",timeout:3500});
    await summary.locator("#" + category).uncheck();
    await target.waitFor({state:"visible",timeout:3500});
    assert.ok(await page.locator("main").isVisible());
    await summary.locator("#" + category).check();
    await target.waitFor({state:"hidden",timeout:3500});
    console.log("PASS reversible no-button", example);
  }
  await page.goto(base + "/privacy-frame/host");
  const privacyFrame = page.locator("iframe");
  await privacyFrame.waitFor({state:"hidden",timeout:3500});
  await summary.locator("#cookieConsent").uncheck();
  await privacyFrame.waitFor({state:"visible",timeout:3500});
  await summary.locator("#cookieConsent").check();
  await privacyFrame.waitFor({state:"hidden",timeout:3500});
  console.log("PASS dedicated same-origin Cookie iframe restore");
  for (const example of ["inline","form","carousel","wall"]) {
    await page.goto(base + "/teaser/" + example);
    await page.waitForTimeout(420);
    assert.ok(await page.locator("#float").isVisible());
    console.log("PASS retain no-button", example);
  }
  console.log(`Closed ${closed}/${positives} disposable overlays; ${negatives} protection cases; ${failures.length} failures.`);
  assert.deepEqual(failures, []);
} finally {
  await context.close();
  await new Promise(done => server.close(done));
  await rm(temp, { recursive: true, force: true });
}
