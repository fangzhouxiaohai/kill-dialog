const mode = document.querySelector("#mode");
chrome.storage.local.get({ mode: "auto" }).then(settings => { mode.value = settings.mode; });
mode.onchange = () => chrome.storage.local.set({ mode: mode.value });

const categoryInputs = new Map();
for (const [id, name] of Object.entries(KD_POLICY.categoryLabels)) {
  const key = "category:" + id;
  const label = document.createElement("label");
  const input = document.createElement("input");
  input.type = "checkbox";
  input.id = id;
  input.disabled = true;
  input.onchange = () => chrome.storage.local.set({ [key]: input.checked });
  categoryInputs.set(key, input);
  label.append(input, name);
  document.querySelector("#categories").append(label);
}
chrome.storage.local.get([...categoryInputs.keys()]).then(settings => {
  for (const [key, input] of categoryInputs) {
    input.checked = settings[key] !== false;
    input.disabled = false;
  }
});
chrome.storage.onChanged.addListener((changes, area) => {
  if (area !== "local") return;
  for (const [key, change] of Object.entries(changes)) {
    const input = categoryInputs.get(key);
    if (input) input.checked = change.newValue !== false;
  }
});

const counts = document.querySelector("#counts");
function renderCounts({ detected = 0, closed = 0, privacy = 0 } = {}) {
  counts.textContent = `已识别 ${detected} · 已关闭 ${closed} · Cookie ${privacy}`;
}
chrome.storage.session.get("counts").then(data => renderCounts(data.counts));
chrome.storage.onChanged.addListener((changes, area) => {
  if (area === "session" && changes.counts) renderCounts(changes.counts.newValue);
});

async function showRules() {
  const [tab] = await chrome.tabs.query({active:true,currentWindow:true});
  let site;
  if (tab?.id) {
    try { site = await chrome.tabs.sendMessage(tab.id, {kind:"picked-site"}, {frameId:0}); } catch {}
  }
  const pick = document.querySelector("#pick");
  pick.disabled = !site?.origin || !/^https?:/.test(site.origin);
  if (pick.disabled) return;
  const prefix = "picked:" + encodeURIComponent(site.origin) + ":";
  const container=document.querySelector("#picked");
  container.replaceChildren();
  for (const [key,rule] of Object.entries(await chrome.storage.local.get(null))) {
    if (!key.startsWith(prefix)) continue;
    const remove=document.createElement("button");
    remove.textContent="移除 · " + rule.text.slice(0,28);
    remove.onclick=async () => { await chrome.storage.local.remove(key); await showRules(); };
    container.append(remove);
  }
}
document.querySelector("#pick").onclick=async () => {
  const [tab]=await chrome.tabs.query({active:true,currentWindow:true});
  try {
    await chrome.tabs.sendMessage(tab.id,{kind:"pick"});
    window.close();
  } catch {
    document.querySelector("#picked").textContent="此页面暂时无法点选，请刷新后重试。";
  }
};
showRules();

chrome.storage.onChanged.addListener((changes, area) => {
  if (area === "local" && Object.keys(changes).some(key => key.startsWith("picked:"))) showRules();
});

KDBrowserPrompts.setupPopup();
