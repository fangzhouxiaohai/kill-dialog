// Locate a first-layer notice without activating any of its consent actions.
const KD_PRIVACY_NOTICES = (() => {
  const selector = [
    "#onetrust-banner-sdk", "#truste-consent-content", "#CybotCookiebotDialog",
    ".shopify-pc__banner", ".ccpa_consent_banner", ".orejime-Notice", ".Cookie-notice",
    ".message-container.gu-overlay", ".kth-toast", ".guggen-consent", ".cookie-notification-modal .p-modal__dialog",
    "[class=Cookies_CookiesPopin]", "iframe[id^=sp_message_iframe]"
  ].join(", ");
  const preference = '[role=switch],input:not([type=button]):not([type=hidden]),select,textarea,[contenteditable=true]';
  const accept = /^(?:(?:yes,? )?(?:i )?(?:accept|allow)(?: all)?(?: cookies)?|接受全部|接受所有 cookie|accepter(?:(?: tous)? les cookies)?|tout accepter|alle (?:cookies )?akzeptieren|すべて(?:同意|許可))$/;
  const isBounded = node => {
    const rect = node.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0 && rect.width * rect.height < innerWidth * innerHeight * .85;
  };
  const verifiedGuardianFrames = new WeakMap();
  if (location.hostname === "www.theguardian.com") addEventListener("message", event => {
    if (event.origin !== "https://sourcepoint.theguardian.com" || event.data !== "kd-optional-guardian-cookie-notice") return;
    const frame = [...document.querySelectorAll('iframe[id^="sp_message_iframe"]')].find(node => node.contentWindow === event.source);
    if (frame && new URL(frame.src).origin === event.origin) verifiedGuardianFrames.set(frame, {src:frame.src, at:performance.now()});
  });
  function guardianContainer(frame) {
    const seen = verifiedGuardianFrames.get(frame);
    if (seen && seen.src === frame.src && performance.now() - seen.at < 6000 &&
        frame.parentElement?.id === frame.id.replace("iframe", "container") &&
        frame.parentElement.childElementCount === 1) return frame.parentElement;
    return null;
  }
  function presentation(panel) {
    const text = panel.innerText || "";
    if (/(?:must (?:accept|choose|consent)|consent or pay|subscribe (?:or|to continue)|pay to (?:continue|access)|(?:accept|agree) to (?:continue|access))/i.test(text)) return {};
    const site = panel.ownerDocument.location.hostname;
    if (site === "www.theguardian.com" && panel.firstElementChild && guardianContainer(panel.firstElementChild) === panel)
      return {fullNotice:true, lockClass:"sp-message-open"};
    if (site === "www.louvre.fr" && panel.classList.contains("Cookies_CookiesPopin") &&
        panel.querySelector(".Cookies_CookiesPopin_mask") && panel.querySelector(".Cookies_CookiesPopin_popin") &&
        /modify your preferences at any time/i.test(text) && /bottom on each page/i.test(text)) return {fullNotice:true};
    if (site === "www.nationalgallery.org.uk" && panel.id === "CybotCookiebotDialog" &&
        /change or withdraw your consent any time from the cookie declaration/i.test(text) &&
        /we use some essential cookies/i.test(text) && /reject all cookies/i.test(text)) {
      const scrim = panel.ownerDocument.querySelector("#CookiebotDialogScreen, .CookiebotDialogScreen, #CybotCookiebotDialogBodyUnderlay");
      if (scrim) return {scrim};
    }
    if (panel.id === "onetrust-banner-sdk" && panel.parentElement?.id === "onetrust-consent-sdk") {
      const governsOnlyOptionalAds = site === "soundcloud.com" &&
        /when you accept, you will get personalized ads/i.test(text) && /withdraw your consent at any time/i.test(text);
      const neutralClose = site === "www.amtrak.com" && /by clicking .allow all cookies/i.test(text) && /disable all/i.test(text) &&
        panel.querySelector('button.onetrust-close-btn-handler[aria-label="Close" i]');
      const scrim = panel.parentElement.querySelector(":scope > .onetrust-pc-dark-filter");
      if ((governsOnlyOptionalAds || neutralClose) && scrim) return {scrim};
    }
    return {};
  }
  function hint(node, text) {
    return Boolean(node.closest(selector) && /privacy|consent|cookies?|personal data|tracking technologies|your choices|偏好|隐私/i.test(text));
  }
  function locate(container, controls, text, {visible, cssVisible, label, normalize, privacyActions, controlSelector, modalDialog}) {
    if (location.hostname === "sourcepoint.theguardian.com" && window.parent !== window &&
        container.matches(".message-container.gu-overlay") && /some are optional/i.test(text) &&
        /at any time by going to .privacy settings. at the bottom/i.test(text) && /are you happy to accept cookies/i.test(text) &&
        !/subscribe or|consent or pay|pay to|must consent/i.test(text) &&
        controls.some(node => /^no, thank you$/i.test(node.textContent.trim()))) {
      window.parent.postMessage("kd-optional-guardian-cookie-notice", "https://www.theguardian.com");
      return null;
    }
    const names = new Set(controls.filter(visible).flatMap(control =>
      [label(control).split(/,\s+opens? /)[0], normalize(control.textContent)]));
    const accepts = [...names].some(name => accept.test(name));
    const alternative = [...names].some(name => !accept.test(name) && (privacyActions.has(name) ||
      /^(?:set preferences|show purposes|reject everything, except technical cookies)$/.test(name)));
    const binary = /(?:can|may) we use cookies/i.test(text) && names.has("yes") && names.has("no");
    const dismiss = [...names].some(name => /^(?:close|dismiss) (?:this |the )?(?:cookie|consent) (?:notice|banner)$/.test(name));
    const informational = (/cookie[-_ ]?notice/i.test(container.id + " " + container.className) &&
      [...names].some(name => /^(?:okay|got it)$/.test(name))) ||
      (container.matches(".kth-toast") && accepts && /by using .{2,50}, you agree to our terms of use/i.test(text) && /cookie policy/i.test(text));
    if (!(accepts && alternative) && !binary && !dismiss && !informational) {
      return container.parentElement?.closest(selector) ? null : {protect:true};
    }
    let panel = container.closest("#onetrust-banner-sdk, #truste-consent-track") || container;
    // A viewport-sized pointer-transparent portal can anchor a much smaller interactive notification.
    let boundedChild;
    while (panel && panel !== document.body) {
      const style = getComputedStyle(panel);
      if (isBounded(panel) && (panel === container || ["absolute","relative"].includes(style.position))) boundedChild = panel;
      if (["fixed", "sticky"].includes(style.position)) {
        if (boundedChild && !isBounded(panel) && style.pointerEvents === "none") panel = boundedChild;
        break;
      }
      panel = panel.parentElement;
    }
    if ((!panel || panel === document.body) && window !== window.top) {
      const frame = window.frameElement;
      const rect = container.getBoundingClientRect();
      if (frame && rect.width >= innerWidth * .85 && rect.height >= innerHeight * .8 &&
          !document.querySelector("main,nav,form") && !container.querySelector(preference) &&
          ![...document.querySelectorAll(controlSelector)].some(node => visible(node) && !container.contains(node))) {
        let wrapper = frame;
        while (wrapper && wrapper !== frame.ownerDocument.body && !["fixed","sticky"].includes(getComputedStyle(wrapper).position)) {
          if (wrapper.parentElement?.children.length !== 1) break;
          wrapper = wrapper.parentElement;
        }
        if (wrapper && ["fixed","sticky"].includes(getComputedStyle(wrapper).position)) panel = wrapper;
      }
    }
    const firstLayer = panel && panel !== document.body && !panel.closest("#onetrust-pc-sdk") && !panel.matches(modalDialog) &&
      ![...panel.querySelectorAll(preference)].some(input => cssVisible(input) &&
        !(input.matches("select") && /language|locale|lang-select/i.test(input.id + " " + input.className + " " + input.getAttribute("aria-label"))));
    return {category:"cookieConsent", notice:firstLayer ? panel : undefined};
  }
  function onPreferencesOpened(restore) {
    function clicked(event) {
      if (!event.isTrusted) return;
      const control = event.composedPath().find(node => node?.matches?.("button, a, [role=button], input[type=button]"));
      if (!control) return;
      const names = [control.getAttribute("aria-label"), control.title, control.value, control.textContent];
      if (names.some(name => /^(?:cookie(?:s)? (?:settings|preferences|declaration)|your privacy choices|privacy settings|manage (?:my |your )?(?:cookie preferences|cookies)|personnaliser les cookies|cookie-einstellungen|隐私选项|管理 cookie|cookie 设置)(?:, opens? .+)?$/i.test((name || "").trim()))) restore();
    }
    addEventListener("click", clicked, true);
    if (window !== window.top) {
      try { window.top.addEventListener("click", clicked, true); } catch { /* Cross-origin frames have their own listener. */ }
    }
  }
  return {selector,hint,locate,presentation,guardianContainer,onPreferencesOpened};
})();
