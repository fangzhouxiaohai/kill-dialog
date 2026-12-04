import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { mkdtemp, mkdir, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { join } from "node:path";
import { homedir, tmpdir } from "node:os";
import { promisify } from "node:util";

const work = await mkdtemp(join(tmpdir(), "kd-safari-offer-"));
const run = promisify(execFile);
const events = new Map();
const server = createServer((req, res) => {
  const url = new URL(req.url, "http://127.0.0.1");
  if (url.pathname === "/action") {
    const language = url.searchParams.get("lang");
    events.get(language)?.push(url.searchParams.get("action"));
    res.writeHead(204).end();
    return;
  }
  const lang = url.searchParams.get("lang");
  if (!events.has(lang)) { res.writeHead(404).end(); return; }
  const zh = lang === "zh";
  res.setHeader("content-type", "text/html; charset=utf-8");
  res.end(`<!doctype html><html lang="${lang}"><meta charset="utf-8"><title>KillDialog Safari fixture</title>
    <style>body{font:17px system-ui;height:160vh}#offer{position:fixed;top:65px;right:16px;width:min(430px,80vw);padding:20px;background:white;box-shadow:0 4px 18px #aaa}button{padding:8px 10px;margin:7px}</style>
    <main><h1>Reference article</h1><a href="#stay">Download Chrome release notes</a><button id="stay">Close</button></main>
    <div id="offer" ${zh ? "" : 'role="group"'}><h2>${zh ? "选择 Chrome" : "Choose Chrome"}</h2>
    <p>${zh ? "使用 Google Chrome 浏览网页" : "Google recommends using Chrome"}</p>
    <label><input id="check" type="checkbox"> ${zh ? "请勿再显示" : "Don't show this again"}</label><div>
    <button id="decline">${zh ? "不使用 Chrome" : "Don't use Chrome"}</button>
    <button id="download">${zh ? "下载 Chrome" : "Download Chrome"}</button></div></div>
    <script>for(const id of ['check','decline','download','stay']) document.getElementById(id).onclick=()=>{
      fetch('/action?lang=${lang}&action='+id,{method:'POST'});
      if(id==='decline') document.getElementById('offer').remove();
    }</script></html>`);
});
try {
  const installed = process.argv.includes("--observe-installed");
  const binary = process.env.KD_SAFARI_TEST_BIN || join(work, "safari-test");
  if (!process.env.KD_SAFARI_TEST_BIN) {
    const src = installed ? [] : ["Model","Policy","ScreenshotText","Store","Judge","AX","Actuator","BrowserPrompt","WebScanner","Watcher"];
    await run("swiftc", ["-parse-as-library", "-whole-module-optimization", "-swift-version", "5", ...src.map(n => "app/macos/Sources/" + n + ".swift"),
      installed ? "tools/test-macos-safari-installed.swift" : "tools/test-macos-safari-promotion.swift", "-o", binary]);
  }
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  for (const lang of (installed ? ["zh"] : ["zh","en"])) {
    events.set(lang, []);
    const state = join(work, "support-" + lang);
    await mkdir(state);
    const args = ["http://127.0.0.1:" + server.address().port + "/?lang=" + lang];
    if (installed) args.push(join(homedir(), "Library/Application Support/KillDialog/logs.jsonl"), process.env.KD_SAFARI_PUBLIC_URL || "https://www.allbirds.com/");
    else if (lang === "zh" && process.argv.includes("--public")) args.push("--public");
    try {
      const { stdout } = await run(binary, args, { env: { ...process.env, CFFIXED_USER_HOME: state }, timeout: 90000 });
      console.log(stdout.trim());
    } catch (error) {
      console.error(String(error.stdout || "").trim(), String(error.stderr || "").trim());
      console.error("Recorded fixture actions", JSON.stringify(events.get(lang)));
      throw error;
    }
    assert.deepEqual(events.get(lang), ["decline"]);
    console.log("PASS", lang, "one neutral decline; zero checkbox, download, or adjacent button actions");
  }
} finally {
  if (server.listening) await new Promise(resolve => server.close(resolve));
  await rm(work, { recursive: true, force: true });
}
