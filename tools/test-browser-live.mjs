import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";

async function ikea(page, setMode, setCategory) {
  await page.goto("https://www.ikea.com/us/en/", { waitUntil: "domcontentloaded", timeout: 20000 });
  const panel = page.locator("#onetrust-banner-sdk");
  await panel.waitFor({ timeout: 12000 });
  await panel.evaluate(node => {
    window.kdConsentActions = [];
    node.addEventListener("click", event => window.kdConsentActions.push(event.target.textContent), true);
  });
  const rect = await panel.boundingBox();
  await setCategory("cookieConsent", false);
  await setMode("auto");
  await page.waitForTimeout(500);
  assert.ok(await panel.isVisible(), "disabled Cookie category preserves the IKEA notice");
  await setCategory("cookieConsent", true);
  await panel.waitFor({ state: "hidden", timeout: 6000 });
  const result = await page.evaluate(({ x, y, width, height }) => {
    const under = document.elementFromPoint(x + width / 2, y + height / 2);
    const scroller = document.scrollingElement;
    const initial = scroller.scrollTop;
    scroller.scrollTop += 80;
    return {
      consentActions: window.kdConsentActions,
      underlyingPage: !!under && !under.closest("#onetrust-consent-sdk"),
      scrollable: scroller.scrollTop > initial
    };
  }, rect);
  assert.deepEqual(result, { consentActions: [], underlyingPage: true, scrollable: true });
  await setCategory("cookieConsent", false);
  await panel.waitFor({ state: "visible", timeout: 5000 });
  return { rect, ...result, restored: true };
}

async function intercom(page, setMode, setCategory) {
  await page.goto("https://www.intercom.com/", { waitUntil: "domcontentloaded", timeout: 20000 });
  const close = page.getByRole("button", { name: "Close banner", exact: true });
  await close.waitFor({ timeout: 12000 });
  await setCategory("marketing", false);
  await setMode("auto");
  await page.waitForTimeout(500);
  assert.ok(await close.isVisible(), "disabled marketing category preserves the Intercom banner");
  await setCategory("marketing", true);
  await close.waitFor({ state: "hidden", timeout: 6000 });
  assert.ok(await page.locator("#shared-header").isVisible());
  return { navigationPresent: true };
}

async function run(temp, extension, name, verify) {
  const context = await chromium.launchPersistentContext(join(temp, name), {
    executablePath: process.env.KD_CHROMIUM,
    viewport: { width: 1376, height: 796 },
    args: [`--disable-extensions-except=${extension}`, `--load-extension=${extension}`]
  });
  try {
    const worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker", { timeout: 8000 });
    const setMode = value => worker.evaluate(mode => chrome.storage.local.set({ mode }), value);
    await setMode("shadow");
    const setCategory = (id, enabled) => worker.evaluate(([id, enabled]) => chrome.storage.local.set({ ["category:" + id]: enabled }), [id, enabled]);
    const result = await verify(context.pages()[0], setMode, setCategory);
    await worker.evaluate(async () => {
      for (let n = 0; n < 30; n++) {
        const { counts } = await chrome.storage.session.get("counts");
        if (counts?.closed === 1) return;
        await new Promise(done => setTimeout(done, 100));
      }
      throw new Error("Missing confirmed close in the extension's session counters");
    });
    const counts = await worker.evaluate(async () => (await chrome.storage.session.get("counts")).counts);
    assert.equal(counts.detected, 1);
    if (name === "ikea") assert.equal(counts.privacy, 1);
    console.log("PASS", name, JSON.stringify({ ...result, counts }));
  } finally {
    await context.close();
  }
}

const temp = await mkdtemp(join(tmpdir(), "kd-real-surfaces-"));
try {
  const extension = join(temp, "extension");
  execFileSync("unzip", ["-q", process.argv[2], "-d", extension]);
  const tests = await Promise.allSettled([run(temp, extension, "ikea", ikea), run(temp, extension, "intercom", intercom)]);
  for (const test of tests) if (test.status === "rejected") throw test.reason;
} finally {
  await rm(temp, { recursive: true, force: true });
}
