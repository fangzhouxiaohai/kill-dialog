if (typeof importScripts === "function") importScripts("browser-prompts.js");
globalThis.KDBrowserPrompts?.install();

let writes = Promise.resolve();

chrome.runtime.onMessage.addListener((event, sender) => {
  const field = event?.kind;
  if (!sender.tab || !["detected", "closed", "privacy"].includes(field)) return;
  writes = writes.catch(() => {}).then(async () => {
    const { counts = { detected: 0, closed: 0 } } = await chrome.storage.session.get("counts");
    counts[field] = (counts[field] || 0) + 1;
    if (field === "privacy") counts.detected++;
    await chrome.storage.session.set({ counts });
  });
});

chrome.runtime.onMessage.addListener((event,sender) => {
  if (event?.kind === "picked-finish" && sender.tab)
    chrome.tabs.sendMessage(sender.tab.id,{kind:"stop-picking"}).catch(() => {});
});
