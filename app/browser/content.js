(() => {
  const categories = Object.entries(KD_POLICY.categories).map(([id, pattern]) => [id, new RegExp(pattern, "i")]);
  const rank = new Map(categories.map(([id], i) => [id, i]));
  const categoryKeys = categories.map(([id]) => "category:" + id);
  const disabledCategories = new Set();
  const protectedText = new RegExp(KD_POLICY.protectedText, "i");
  const invitationCopy = new RegExp(KD_POLICY.categories.accountInvitation, "ig");
  const dismissLabels = new Set(KD_POLICY.dismissLabels);
  const normalize = text => (text || "").trim().toLowerCase().replace(/\s+/g, " ");
  const privacyActions = new Set([...KD_POLICY.privacyActions.map(normalize), "accepter les cookies", "refuser les cookies", "customize cookies", "decline"]);
  const controlSelector = 'button, a, [role="button"], input[type="button"]';
  const openPopover = globalThis.kdOpenPopover = CSS.supports("selector(:popover-open)") ? "[popover]:popover-open" : null;
  const modalDialog = globalThis.kdModalDialog = CSS.supports("selector(dialog:modal)") ? "dialog:modal" : "dialog[open]";
  const semantic = ['dialog[open]', '[role="dialog"]', '[role="alertdialog"]', '[aria-modal="true"]', openPopover,
    '[role="tooltip"]', '[role="alert"]', '[role="status"]'].filter(Boolean).join(", ");
  const marker = /(?:^|[\s_-])(?:modal|popup|popover|overlay|interstitial|drawer|tooltip|tour|onboarding|coachmark|walkthrough|toast|chat-widget|banner)(?:$|[\s_-])/i;
  const tourSelector = ".shepherd-element, .introjs-tooltip, .driver-popover, .react-joyride__tooltip";
  const bannerSelector = '[class~="top-banner"], [class~="announcement-banner"], [data-announcement-banner], [class~="promo-banner"]';
  const hiddenNotices = new Map();
  let manualPrivacy = false;
  KD_PRIVACY_NOTICES.onPreferencesOpened(() => {
    manualPrivacy = true;
    restoreNotices("cookieConsent");
  });
  const roots = new Set([document]);
  globalThis.kdRoots = () => [...roots];
  const states = new Map();
  let mode = "off"; // Wait for the saved preference before acting.
  let lastInput = -Infinity;
  let timer;

  function composedWithin(element, container) {
    for (let node = element; node; node = node.parentElement || node.getRootNode().host) {
      if (node === container) return true;
    }
    return false;
  }

  function cssVisible(element) {
    if (element.checkVisibility) {
      return element.checkVisibility({ opacityProperty: true, visibilityProperty: true, checkOpacity: true, checkVisibilityCSS: true });
    }
    if (!element.getClientRects().length || getComputedStyle(element).visibility !== "visible") return false;
    for (let node = element; node; node = node.parentElement || node.getRootNode().host) {
      const style = getComputedStyle(node);
      if (style.opacity === "0" || style.contentVisibility === "hidden") return false;
    }
    return true;
  }
  globalThis.kdCssVisible = cssVisible;

  function visible(element) {
    const rect = element.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0 && rect.bottom > 0 && rect.right > 0 &&
      rect.top < innerHeight && rect.left < innerWidth &&
      cssVisible(element);
  }

  function label(control) {
    return normalize(control.getAttribute("aria-label") || control.getAttribute("title") ||
      control.value || control.textContent);
  }

  function reachable(element) {
    const root = element.getRootNode();
    // A wrapped inline link's bounding box can put its center over the other button.
    return Array.from(element.getClientRects()).some(rect => {
      const left = Math.max(0, rect.left), right = Math.min(innerWidth, rect.right);
      const top = Math.max(0, rect.top), bottom = Math.min(innerHeight, rect.bottom);
      if (right <= left || bottom <= top) return false;
      const x = (left + right) / 2, y = (top + bottom) / 2;
      const outerHit = document.elementFromPoint(x, y);
      if (root !== document && !composedWithin(root.host, outerHit) && !composedWithin(outerHit, root.host)) return false;
      return composedWithin(root.elementFromPoint?.(x, y), element);
    });
  }

  globalThis.kdReachable = reachable;

  function categoryOf(text) {
    if (/ce site utilise des cookies|personnaliser les cookies/i.test(text)) return "cookieConsent";
    return categories.find(([, pattern]) => pattern.test(text))?.[0];
  }

  function analyze(container) {
    if (!visible(container)) return null;
    const privacyFrame = KD_PRIVACY_NOTICES.guardianContainer(container);
    if (privacyFrame) return manualPrivacy ? {protect:true} : {category:"cookieConsent",notice:privacyFrame};
    if (container.matches("header, nav, [role=navigation], [role=banner]") &&
        container.querySelector("nav, [role=navigation], a[href]")) return null;
    const controls = [...container.querySelectorAll(controlSelector)];
    const fragments = [container.getAttribute("aria-label"), container.innerText];
    for (const root of roots) {
      if (root === container.getRootNode() || !composedWithin(root.host, container)) continue;
      controls.push(...root.querySelectorAll(controlSelector));
      for (const child of root.children) fragments.push(child.innerText);
    }
    const text = fragments.filter(Boolean).join(" ").slice(0, 5000);
    const specific = KD_NUISANCE.analyze(container, text, controls, visible, reachable);
    if (specific) return specific;
    const membershipNudge = /sign in(?:, save money| to save [0-9]{1,2}\s*%)/i.test(text) &&
      !container.querySelector("form, input, textarea, [contenteditable=true]") &&
      controls.some(control => /^dismiss sign-in info\.?$/.test(label(control)));
    let safetyText = membershipNudge ? text.replace(/sign[ -]?in/gi, "") : text;
    if (!container.closest("form") && !container.querySelector('form,input:not([type=hidden]):not([type=button]),textarea,select,[contenteditable=true],[role=textbox]') &&
        controls.some(control => visible(control) && dismissLabels.has(label(control)))) {
      safetyText = safetyText.replace(invitationCopy, phrase => phrase.replace(/^sign in\b/i, ""));
    }
    if (protectedText.test(safetyText)) return { protect: true };
    const cashOffer = /get\s+[$€£]\s*\d+(?:[.,]\d+)?(?:\s+[a-z]{3})?\s+off\b/i.test(text) &&
      /(?:log in to claim (?:this |your )?offer|for new guests)/i.test(text) &&
      !container.querySelector("form, input, textarea, select, [contenteditable=true]");
    let category = categoryOf(text) || (cashOffer ? "marketing" : undefined);
    if (category === "accountInvitation" && (container.closest("form") ||
        container.querySelector("form,input:not([type=button]):not([type=hidden]),textarea,select,[contenteditable=true]"))) return { protect: true };
    if (category === "cookieConsent" || KD_PRIVACY_NOTICES.hint(container, text)) {
      if (manualPrivacy) return {protect:true};
      return KD_PRIVACY_NOTICES.locate(container, controls, text, {
        visible, cssVisible, label, normalize, privacyActions, controlSelector, modalDialog
      });
    }
    const banner = container.matches(bannerSelector) && controls.some(control =>
      /^(close banner|关闭横幅)$/.test(label(control)));
    if (!category && banner) category = "marketing";
    if (!category && container.matches(tourSelector)) category = "onboardingTour";
    if (!category) return null;
    let active = document.activeElement;
    while (active?.shadowRoot?.activeElement) active = active.shadowRoot.activeElement;
    if (active?.matches('input:not([type="button"]), textarea, select, [contenteditable]:not([contenteditable="false"]), [role="textbox"]') &&
        composedWithin(active, container)) return null;
    const dismiss = controls.filter(control => dismissLabels.has(label(control)) &&
      (!membershipNudge || /^dismiss sign-in info\.?$/.test(label(control))) &&
      !control.matches(":disabled, [aria-disabled=true]") && visible(control) &&
      (!control.matches("a[href]") || control.getAttribute("href") === "#") &&
      (!control.matches("button") || !control.form || control.type === "button"));
    dismiss.sort((a, b) => Number(/^(?:close|dismiss|关闭|×|✕|✖|x)/.test(label(b))) -
      Number(/^(?:close|dismiss|关闭|×|✕|✖|x)/.test(label(a))));
    const control = dismiss.find(reachable);
    if (!control && !container.matches(semantic) && !container.matches(tourSelector) &&
        !marker.test(container.id + " " + container.className) && !/teaser/i.test(container.id + " " + container.className)) return null;
    const standalone = !control && ["marketing","onboardingTour"].includes(category) &&
      getComputedStyle(container).position === "fixed" &&
      /(?:^|[ _-])(?:offer-popup|promo-popup|feature-teaser|whats-new-teaser)(?:$|[ _-])/i.test(container.id + " " + container.className) &&
      !container.querySelector("form, input, select, textarea, button, a, [role=button], [contenteditable], nav, header, footer, [aria-roledescription], [role=navigation]") &&
      !container.matches("[aria-modal=true], [aria-roledescription]") && text.length <= 600;
    return { category, control, notice: standalone ? container : undefined };
  }

  // Hide a first-layer notice locally without calling any consent or preference action.
  // Keep its DOM and original display so switching out of automatic mode restores it.
  function hideNotice(panel, owner, category) {
    const page = panel.ownerDocument, viewport = page.defaultView;
    const {innerWidth, innerHeight} = viewport;
    const {fullNotice, scrim, lockClass} = category === "cookieConsent" ? KD_PRIVACY_NOTICES.presentation(panel) : {};
    const landmarks = category === "cookieConsent" ? "main, nav, [role=main], [role=navigation], header a[href]" :
      "main, nav, header, [role=main], [role=navigation]";
    if (panel.querySelector(landmarks) ||
        page.querySelector("main[inert], [role=main][inert], main[aria-hidden=true]") ||
        page.querySelector(modalDialog) ||
        [page.documentElement, page.body].some(node =>
          node && /hidden|clip/.test(getComputedStyle(node).overflowY) &&
          page.documentElement.scrollHeight > innerHeight && !lockClass)) return false;
    const bounds = panel.getBoundingClientRect();
    if (bounds.width * bounds.height > innerWidth * innerHeight * 0.85 && !fullNotice) return false;
    const changed = [panel, scrim].filter(Boolean).map(node => [node, node.style.getPropertyValue("display"), node.style.getPropertyPriority("display")]);
    for (const [node] of changed) node.style.setProperty("display", "none", "important");
    const unlocked = lockClass && page.documentElement.classList.contains(lockClass);
    if (unlocked) page.documentElement.classList.remove(lockClass);
    function restore() {
      for (const [node, value, priority] of changed) if (node.isConnected && node.style.getPropertyValue("display") === "none" &&
          node.style.getPropertyPriority("display") === "important") node.style.setProperty("display", value, priority);
      if (unlocked && panel.isConnected && cssVisible(panel)) page.documentElement.classList.add(lockClass);
    }
    const x = Math.max(0, Math.min(innerWidth - 1, bounds.x + bounds.width / 2));
    const y = Math.max(0, Math.min(innerHeight - 1, bounds.y + bounds.height / 2));
    const behind = page.elementFromPoint(x, y);
    let blocked = !behind || behind.closest("[inert], [aria-modal=true], .onetrust-pc-dark-filter, [class*=backdrop i], [class*=scrim i]");
    for (let node = behind; !blocked && node && node !== page.body; node = node.parentElement) {
      if (getComputedStyle(node).position !== "fixed" || node.matches("main,[role=main]")) continue;
      const rect = node.getBoundingClientRect();
      blocked = rect.width >= innerWidth * .98 && rect.height >= innerHeight * .92;
    }
    if (visible(panel) || blocked) {
      restore();
      return false;
    }
    hiddenNotices.set(panel, { restore, owner, category });
    return true;
  }

  function restoreNotices(category) {
    for (const [panel, entry] of hiddenNotices) {
      if (category && entry.category !== category) continue;
      const { restore, owner } = entry;
      hiddenNotices.delete(panel);
      states.delete(owner);
      globalThis.kdForget(owner);
      restore();
    }

  }

  function candidates() {
    const result = new Set();
    for (const root of roots) {
      for (const notice of root.querySelectorAll(KD_PRIVACY_NOTICES.selector)) result.add(notice);
      for (const panel of KD_NUISANCE.candidates(root)) result.add(panel);
      for (const element of root.querySelectorAll(semantic + ", [id], [class], [style]")) {
        if (!(element instanceof HTMLElement) || element === document.body || element === document.documentElement) continue;
        if (element.matches(semantic) || element.matches(tourSelector) || element.matches(bannerSelector)) {
          result.add(element);
          continue;
        }
        if (!element.hasAttribute("style") && !marker.test(element.id + " " + element.className) &&
            !/(?:feature|whats-new)-teaser/i.test(element.id + " " + element.className)) continue;
        const style = getComputedStyle(element);
        if (style.position === "fixed" || (style.position === "absolute" && marker.test(element.id + " " + element.className))) {
          const rect = element.getBoundingClientRect();
          if (rect.width < innerWidth * 0.98 || rect.height < innerHeight * 0.92) result.add(element);
        }
      }
      for (const control of root.querySelectorAll(controlSelector)) {
        const name = label(control);
        const privacy = privacyActions.has(name);
        if (!privacy && !dismissLabels.has(name)) continue;
        for (let node = control.parentElement, depth = 0; node && depth < 7; node = node.parentElement, depth++) {
          if (node === document.body) break;
          if (result.has(node) && !privacy) break;
          const position = getComputedStyle(node).position;
          if (position !== "fixed" && !(privacy && position === "sticky")) continue;
          const rect = node.getBoundingClientRect();
          const localPanel = rect.width < innerWidth * 0.98 || rect.height < innerHeight * 0.92;
          const modalRegion = !localPanel && !privacy && !node.querySelector("main, nav, [role=main]") &&
            node.innerText.length < 1200 && categoryOf(node.innerText) === "regionSuggestion";
          if (rect.width >= 90 && rect.height >= 35 && (localPanel || modalRegion)) result.add(node);
          break;
        }
      }
    }
    return result;
  }

  const reports = new WeakMap();
  globalThis.kdForget = element => reports.delete(element);
  const report = globalThis.kdReport = (element, kind) => {
    const previous = reports.get(element) || {};
    const field = kind === "privacy" ? "detected" : kind;
    if (previous[field]) return;
    previous[field] = true;
    reports.set(element, previous);
    chrome.runtime.sendMessage({ kind }).catch(() => {});
  };

  function scan() {
    timer = undefined;
    if (globalThis.kdPicking || mode === "off" || document.visibilityState !== "visible") return;
    const seen = new Set();
    const now = performance.now();
    const analyzed = [...candidates()].flatMap(element => {
      const candidate = analyze(element);
      return candidate ? [{ element, candidate }] : [];
    });
    const protectedPanels = analyzed.filter(({ candidate }) => candidate.protect);
    const disabledPanels = analyzed.filter(({ candidate }) => disabledCategories.has(candidate.category));
    const privacyPanels = analyzed.filter(({ candidate }) => candidate.category === "cookieConsent");
    for (const { element, candidate } of analyzed) {
      const overlaps = other => composedWithin(element, other.element) || composedWithin(other.element, element);
      if (protectedPanels.some(overlaps)) continue;
      if (disabledPanels.some(other => overlaps(other) && rank.get(other.candidate.category) <= rank.get(candidate.category))) continue;
      if (candidate.category === "cookieConsent" && privacyPanels.some(other => {
        if (other.element === element) return false;
        if (!candidate.notice && other.candidate.notice && composedWithin(element, other.element)) return true;
        return composedWithin(other.element, element) && (!!other.candidate.notice || !candidate.notice);
      })) continue;
      const owner = candidate.notice || element;
      seen.add(owner);
      let state = states.get(owner);
      if (!state) {
        state = { at: now, user: now - lastInput < 850, attempted: false };
        states.set(owner, state);
        report(owner, candidate.category === "cookieConsent" ? "privacy" : "detected");
      }
      if (mode !== "auto" || state.user || state.attempted || (!candidate.control && !candidate.notice)) continue;
      if (now - lastInput < 850) { schedule(950); continue; }
      if (candidate.notice) {
        if (now < (state.retryAt || 0)) continue;
        const restore = candidate.inlinePromotion ? KD_NUISANCE.hidePromotion(candidate.notice) : null;
        if (restore) hiddenNotices.set(candidate.notice, {restore, owner, category:candidate.category});
        if (restore || !candidate.inlinePromotion && hideNotice(candidate.notice, owner, candidate.category)) {
          state.attempted = true;
          report(owner, "closed");
        } else {
          state.retryAt = now + 900;
          schedule(950);
        }
        continue;
      }
      state.attempted = true;
      candidate.control.click();
      if (!element.isConnected || !cssVisible(element)) report(element, "closed");
      else setTimeout(() => {
        if (!element.isConnected || !cssVisible(element)) report(element, "closed");
      }, 700);
      // Re-scan after each action so its effects cannot invalidate another target.
      schedule(240);
      break;
    }
    for (const element of states.keys()) {
      if (!element.isConnected || (!seen.has(element) && !visible(element))) {
        states.delete(element);
        if (element.isConnected && !hiddenNotices.has(element)) reports.delete(element);
      }
    }
  }

  function schedule(delay = 100) {
    if (timer !== undefined) return;
    timer = setTimeout(scan, delay);
  }

  const observer = new MutationObserver(records => {
    for (const record of records) {
      for (const node of record.addedNodes) if (node instanceof Element) discover(node);
    }
    schedule();
  });
  function observe(root) {
    observer.observe(root, { subtree: true, childList: true, characterData: true,
      attributes: true, attributeFilter: ["open", "hidden", "style", "class", "aria-hidden", "aria-label", "aria-modal", "role"] });
  }
  function discover(parent) {
    for (const element of [parent, ...parent.querySelectorAll("*")]) {
      if (!element.shadowRoot || roots.has(element.shadowRoot)) continue;
      roots.add(element.shadowRoot);
      observe(element.shadowRoot);
      discover(element.shadowRoot);
    }
  }
  for (const type of ["pointerdown", "keydown"]) {
    addEventListener(type, event => { if (event.isTrusted) lastInput = performance.now(); }, true);
  }
  for (const type of ["visibilitychange", "toggle", "transitionend", "animationend", "scroll", "resize"]) {
    addEventListener(type, () => schedule(), { capture: true, passive: true });
  }
  observe(document);
  setInterval(() => {
    for (const [node, entry] of hiddenNotices) if (!node.isConnected) {
      entry.restore();
      hiddenNotices.delete(node);
    }
    for (const root of roots) if (root.host && !root.host.isConnected) roots.delete(root);
    if (document.documentElement && document.visibilityState === "visible" && mode !== "off") {
      discover(document.documentElement);
      schedule();
    }
  }, 2500);
  chrome.storage.local.get(["mode", ...categoryKeys]).then(settings => {
    for (const [id] of categories) if (settings["category:" + id] === false) disabledCategories.add(id);
    mode = settings.mode || "auto";
    schedule();
  });
  chrome.storage.onChanged.addListener((changes, area) => {
    if (area !== "local") return;
    if (changes.mode) {
      mode = changes.mode.newValue || "auto";
      if (mode !== "auto") { restoreNotices(); states.clear(); }
    }
    for (const [id] of categories) {
      const change = changes["category:" + id];
      if (!change) continue;
      if (change.newValue === false) {
        disabledCategories.add(id);
        restoreNotices(id);
      } else disabledCategories.delete(id);
    }
    schedule();
  });
})();
