// The browser owns these preferences. Clearing our override restores the user's underlying setting.
globalThis.KDBrowserPrompts = (() => {
  const services = {
    browserTranslation: "translationServiceEnabled",
    browserSavePassword: "passwordSavingEnabled"
  };
  const storageKey = id => "browserPrompt:" + id;
  const settingsKeys = ["mode", ...Object.keys(services).map(storageKey)];
  let pending = Promise.resolve();

  async function apply() {
    if (!chrome.runtime.getManifest().permissions?.includes("privacy")) return {};
    const preferences = await chrome.storage.local.get(settingsKeys);
    const automatic = (preferences.mode || "auto") === "auto";
    const result = {};
    for (const [id, key] of Object.entries(services)) {
      const setting = chrome.privacy?.services?.[key];
      if (!setting) continue;
      const selected = preferences[storageKey(id)] === true;
      try {
        let state = await setting.get({});
        const owned = state.levelOfControl === "controlled_by_this_extension";
        const available = owned || state.levelOfControl === "controllable_by_this_extension";
        if (selected && automatic && available && (!owned || state.value !== false)) {
          await setting.set({ value: false, scope: "regular" });
          state = await setting.get({});
        } else if ((!automatic || !selected) && owned) {
          await setting.clear({ scope: "regular" });
          state = await setting.get({});
        }
        result[id] = { selected, available, automatic, active: state.levelOfControl === "controlled_by_this_extension" && state.value === false };
      } catch {
        result[id] = { selected, available: false, automatic, active:false };
      }
    }
    return result;
  }

  function sync() {
    pending = pending.catch(() => {}).then(apply);
    return pending;
  }

  function install() {
    const refresh = () => { sync().catch(() => {}); };
    chrome.storage.onChanged.addListener((changes, area) => {
      if (area === "local" && settingsKeys.some(key => key in changes)) refresh();
    });
    chrome.runtime.onMessage.addListener((event, sender, reply) => {
      if (event?.kind !== "browser-prompt-state" || sender.id !== chrome.runtime.id ||
          sender.url !== chrome.runtime.getURL("popup.html")) return;
      sync().then(reply, () => reply({}));
      return true;
    });
    for (const key of Object.values(services)) chrome.privacy?.services?.[key]?.onChange?.addListener(refresh);
    chrome.runtime.onStartup?.addListener(refresh);
    chrome.runtime.onInstalled?.addListener(refresh);
    refresh();
  }

  async function render() {
    const container = document.querySelector("#browser-prompts");
    const state = await chrome.runtime.sendMessage({ kind: "browser-prompt-state" });
    if (!state) return;
    container.hidden = Object.keys(state).length === 0;
    for (const [id, info] of Object.entries(state)) {
      const input = document.getElementById(id);
      if (!input) continue;
      input.parentElement.hidden = false;
      input.checked = info.selected;
      input.disabled = !info.available && !info.selected;
      input.parentElement.querySelector("small").textContent = !info.available ? "由浏览器策略或其他扩展管理" :
        (info.selected && !info.automatic ? "自动模式下生效" : "");
      input.onchange = async () => {
        input.disabled = true;
        try { await chrome.storage.local.set({ [storageKey(id)]: input.checked }); }
        finally { await render(); }
      };
    }
  }

  function setupPopup() {
    chrome.storage.onChanged.addListener((changes, area) => {
      if (area === "local" && settingsKeys.some(key => key in changes)) render().catch(() => {});
    });
    render().catch(() => {});
  }
  return { install, setupPopup };
})();
