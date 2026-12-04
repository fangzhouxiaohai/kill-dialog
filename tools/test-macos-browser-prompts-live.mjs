import assert from "node:assert/strict";
import { execFile, spawn } from "node:child_process";
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import { setTimeout as pause } from "node:timers/promises";

const chrome = process.env.KD_CHROMIUM;
assert.ok(chrome, "Set KD_CHROMIUM to the Chrome for Testing executable");
const base = await mkdtemp(join(tmpdir(), "kd-native-prompts-"));
const profile = join(base, "profile");
const support = join(base, "isolated");
const dummy = '<div role="dialog" id="site"><button>英语</button><button>中文（简体）</button><button>翻译选项</button><button>关闭</button></div>';
const server = createServer((req, res) => {
  res.setHeader("content-type", "text/html; charset=utf-8");
  const title = req.url === "/fixture" ? "English language detection fixture" : "Adjacent control page";
  res.end('<html lang="en"><title>' + title + '</title><body>' +
    "Our library has an extensive collection of books for young readers and many visitors spend their afternoons studying literature and discussing their favorite authors here. ".repeat(16) + dummy +
    '<script>document.querySelector("#site").onclick = () => document.querySelector("#site").remove()</script></body></html>');
});
const run = promisify(execFile);
let proc, socket;
try {
  const bin = process.env.KD_WATCHER_TEST_BIN || join(base, "watcher-test");
  if (!process.env.KD_WATCHER_TEST_BIN) {
    const files = ["Model", "Policy", "ScreenshotText", "Store", "Judge", "AX", "Actuator", "BrowserPrompt", "WebScanner", "Watcher"];
    await run("swiftc", ["-whole-module-optimization", "-swift-version", "5",
      ...files.map(f => "app/macos/Sources/" + f + ".swift"), "tools/test-macos-browser-watcher.swift", "-o", bin]);
  }
  await mkdir(join(profile, "Default"), { recursive: true });
  await mkdir(support);
  await writeFile(join(profile, "Default", "Preferences"), JSON.stringify({
    intl: { accept_languages: "zh-CN,zh", selected_languages: "zh-CN,zh" },
    translate: { enabled: true }, translate_blocked_languages: ["zh-CN"]
  }));
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  const origin = "http://127.0.0.1:" + server.address().port;
  proc = spawn(chrome, ["--user-data-dir=" + profile, "--no-first-run", "--no-default-browser-check",
    "--force-renderer-accessibility", "--disable-sync", "--disable-background-networking", "--remote-debugging-port=0",
    "about:blank"], { stdio: "ignore" });
  let endpoint = "";
  for (let i = 0; i < 100 && !endpoint; i++) {
    await pause(100);
    try { endpoint = await readFile(join(profile, "DevToolsActivePort"), "utf8"); } catch {}
  }
  const [port, path] = endpoint.trim().split("\n");
  assert.ok(port && path);
  socket = new WebSocket("ws://127.0.0.1:" + port + path);
  await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
  let seq = 0;
  const calls = new Map();
  socket.onmessage = ev => {
    const msg = JSON.parse(ev.data);
    if (calls.has(msg.id)) { calls.get(msg.id)(msg); calls.delete(msg.id); }
  };
  async function command(method, params = {}, sessionId) {
    const id = ++seq;
    const result = new Promise(resolve => calls.set(id, resolve));
    socket.send(JSON.stringify({ id, method, params, sessionId }));
    const msg = await result;
    if (msg.error) throw Error(msg.error.message);
    return msg.result;
  }
  const adjacent = await command("Target.createTarget", { url: origin + "/control", background: true });
  const target = await command("Target.createTarget", { url: origin + "/fixture", newWindow: true });
  await command("Target.activateTarget", target);
  const { sessionId } = await command("Target.attachToTarget", { ...target, flatten: true });
  await pause(3000);
  const { stdout } = await run(bin, [String(proc.pid), "browserTranslation"], {
    env: { ...process.env, CFFIXED_USER_HOME: support }, timeout: 65000
  });
  console.log(stdout.trim());
  const state = await command("Runtime.evaluate", { expression: "document.title+'|'+document.querySelector('#site')?.childElementCount" }, sessionId);
  assert.equal(state.result.value, "English language detection fixture|4");
  const { targetInfos } = await command("Target.getTargets");
  assert.ok(targetInfos.some(t => t.targetId === adjacent.targetId && t.url === origin + "/control"));
  console.log("PASS same-document replica kept all 4 controls; adjacent browser page stayed open");
  console.log("Chrome " + (await command("Browser.getVersion")).product);
} finally {
  socket?.close();
  if (proc && proc.exitCode == null) {
    const stopped = new Promise(resolve => proc.once("exit", resolve));
    proc.kill("SIGTERM");
    await Promise.race([stopped, pause(3000)]);
  }
  if (server.listening) await new Promise(resolve => server.close(resolve));
  await rm(base, { recursive: true, force: true, maxRetries: 4 });
}
