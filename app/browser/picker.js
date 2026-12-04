(() => {
  const origin = location.origin;
  const topOrigin = location.ancestorOrigins?.length ? [...location.ancestorOrigins].at(-1) : origin;
  const prefix = "picked:" + encodeURIComponent(topOrigin) + ":";
  const protectedText = new RegExp(KD_POLICY.protectedText, "i");
  const dismiss = new Set(KD_POLICY.dismissLabels);
  const openPopover = globalThis.kdOpenPopover;
  const semantic = ['dialog[open]', '[role="dialog"]', '[role="alertdialog"]', '[aria-modal=true]', openPopover].filter(Boolean).join(", ");
  const normalized = value => (value || "").toLowerCase().replace(/\s+/g, " ").trim();
  const rules = new Map();
  const hidden = new Map();
  const attempted = new WeakMap();
  let mode = "off";
  let picking = false;
  let outline;
  let timer;

  function floating(el) {
    if (!(el instanceof HTMLElement) || el.matches("body,html,main,nav,header,footer,[role=navigation],[role=main]")) return false;
    const r = el.getBoundingClientRect();
    if (r.width < 55 || r.height < 28 || r.right <= 0 || r.bottom <= 0 || r.left >= innerWidth || r.top >= innerHeight) return false;
    if (el.matches(semantic)) return true;
    const style = getComputedStyle(el);
    return (style.position === "fixed" || style.position === "absolute") &&
      r.width * r.height < innerWidth * innerHeight * .86;
  }

  function fingerprint(el) {
    const text = normalized(el.innerText || el.getAttribute("aria-label"));
    if (text.length < 5 || text.length > 2500 || protectedText.test(text)) return null;
    return { selector: el.id ? "#" + CSS.escape(el.id) : el.localName,
      role: el.getAttribute("role") || "", text, frameOrigin: origin };
  }

  function restore(el) {
    const previous = hidden.get(el);
    if (!previous) return;
    if (el.style.getPropertyValue("display") === "none" && el.style.getPropertyPriority("display") === "important") {
      if (previous.display) el.style.setProperty("display", previous.display, previous.priority);
      else el.style.removeProperty("display");
    }
    hidden.delete(el);
    globalThis.kdForget(el);
  }

  function verify(el) {
    return !el.isConnected || !globalThis.kdCssVisible(el);
  }

  function closePicked(el, key) {
    if (protectedText.test(el.innerText) || el.querySelector('input[type=password]') ||
        el.contains(document.activeElement) && document.activeElement.matches('input,textarea,select,[contenteditable=true]')) return;
    const neutral = [...el.querySelectorAll('button,[role=button]')].find(button =>
      dismiss.has(normalized(button.getAttribute("aria-label") || button.title || button.textContent)) &&
      globalThis.kdCssVisible(button) && globalThis.kdReachable(button) && !button.matches(':disabled,[aria-disabled=true]') &&
      !(button.form && button.type === "submit") && !button.closest("a[href]"));

    globalThis.kdReport(el, "detected");
    const attempt = { key, closed: false };
    attempted.set(el, attempt);
    if (neutral) neutral.click();
    else if (el.matches("dialog[open]")) el.close();
    else if (openPopover && el.matches(openPopover)) el.hidePopover();
    else {
      if (document.querySelector('main[inert], [role=main][inert], main[aria-hidden=true]') ||
          [document.documentElement, document.body].some(node => /hidden|clip/.test(getComputedStyle(node).overflowY) &&
            document.documentElement.scrollHeight > innerHeight)) return;
      const rect = el.getBoundingClientRect();
      hidden.set(el, {key, display:el.style.getPropertyValue("display"), priority:el.style.getPropertyPriority("display")});
      el.style.setProperty("display", "none", "important");
      const x = Math.max(0, Math.min(innerWidth - 1, rect.x + rect.width / 2));
      const y = Math.max(0, Math.min(innerHeight - 1, rect.y + rect.height / 2));
      const under = document.elementFromPoint(x, y);
      if (!under || under.closest(globalThis.kdModalDialog + ', [inert], [aria-modal=true], [class*=backdrop i], [class*=scrim i]')) {
        restore(el);
        return;
      }
    }
    function confirm() {
      if (!verify(el)) return false;
      attempt.closed = true;
      globalThis.kdReport(el, "closed");
      return true;
    }
    if (!confirm()) setTimeout(confirm, 300);
  }

  function scan() {
    timer = null;
    for (const [el, state] of hidden) {
      if (!el.isConnected) hidden.delete(el);
      else if (mode !== "auto" || !rules.has(state.key)) { restore(el); attempted.delete(el); }
    }
    if (mode !== "auto" || picking || !rules.size || document.visibilityState !== "visible") return;
    const roots = globalThis.kdRoots();
    for (const [key, rule] of rules) {
      const matches = roots.flatMap(root => [...root.querySelectorAll(rule.selector)]).filter(el => {
        if (!floating(el) || !globalThis.kdCssVisible(el)) return false;
        const fp = fingerprint(el);
        return fp && fp.role === rule.role && fp.text === rule.text;
      });
      if (matches.length !== 1) continue;
      const el = matches[0];
      const last = attempted.get(el);
      if (last?.key === key && !last.closed) continue;
      if (last?.closed) globalThis.kdForget(el);
      closePicked(el, key);
    }
  }
  function schedule() { if (!timer && (rules.size || hidden.size)) timer=setTimeout(scan,120); }

  function target(event) {
    for (const el of event.composedPath()) {
      if (floating(el) && fingerprint(el)) return el;
    }
    return null;
  }
  function move(event) {
    const el = target(event);
    outline.hidden = !el;
    if (!el) return;
    const rect = el.getBoundingClientRect();
    Object.assign(outline.style,{left:rect.left+"px",top:rect.top+"px",width:rect.width+"px",height:rect.height+"px"});
  }
  function ruleId() {
    if (crypto.randomUUID) return crypto.randomUUID();
    return Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, "0")).join("");
  }
  async function choose(event) {
    if (!event.isTrusted) return;
    event.preventDefault(); event.stopImmediatePropagation();
    const el = target(event);
    if (!el) return;
    const fp = fingerprint(el);
    const existing = [...rules].find(([,rule]) => rule.selector === fp.selector && rule.role === fp.role && rule.text === fp.text);
    await chrome.storage.local.set({[existing?.[0] || prefix + ruleId()]:fp});
    stop();
    chrome.runtime.sendMessage({kind:"picked-finish"}).catch(() => {});
    schedule();
  }
  function consume(event) {
    if (event.isTrusted) { event.preventDefault(); event.stopImmediatePropagation(); }
  }
  const selectionInputs = ["pointerdown", "pointerup", "mousedown", "mouseup"];
  function cancel(event) {
    if (event.key === "Escape") {
      event.preventDefault(); event.stopImmediatePropagation();
      stop();
      chrome.runtime.sendMessage({kind:"picked-finish"}).catch(() => {});
    }
  }
  function stop() {
    globalThis.kdPicking = picking = false;
    outline?.remove();
    for (const type of selectionInputs) removeEventListener(type, consume, true);
    removeEventListener("pointermove",move,true);
    removeEventListener("click",choose,true);
    removeEventListener("keydown",cancel,true);
  }
  chrome.runtime.onMessage.addListener((message, sender, respond) => {
    if (message?.kind === "picked-site") { respond({ origin: topOrigin }); return; }
    if (message.kind === "stop-picking") stop();
    if (message.kind !== "pick" || picking || !document.body) return;
    globalThis.kdPicking = picking = true;
    outline=document.createElement("div");
    outline.style.cssText="pointer-events:none;position:fixed;box-sizing:border-box;border:3px solid #118775;z-index:2147483647";
    outline.hidden=true;
    document.body.append(outline);
    for (const type of selectionInputs) addEventListener(type, consume, true);
    addEventListener("pointermove",move,true);
    addEventListener("click",choose,true);
    addEventListener("keydown",cancel,true);
  });
  chrome.storage.onChanged.addListener((changes,area) => {
    if (area !== "local") return;
    if (changes.mode) mode=changes.mode.newValue || "auto";
    for (const [key, change] of Object.entries(changes)) if (key.startsWith(prefix)) {
      if (change.newValue && (change.newValue.frameOrigin || topOrigin) === origin) rules.set(key,change.newValue);
      else rules.delete(key);
    }
    schedule();
  });
  chrome.storage.local.get(null).then(data => {
    mode=data.mode || "auto";
    for (const [key,rule] of Object.entries(data)) if (key.startsWith(prefix) && (rule.frameOrigin || topOrigin) === origin) rules.set(key,rule);
    schedule();
  });
  new MutationObserver(schedule).observe(document,{childList:true,subtree:true,characterData:true,attributes:true,
    attributeFilter:["open","hidden","aria-hidden","class","style"]});
  addEventListener("visibilitychange",schedule);
  setInterval(schedule, 2200);
})();
