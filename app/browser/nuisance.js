// Scoped exceptions for invitation cards and mixed promotional bars. Never dispatch a CTA to hide a banner.
const KD_NUISANCE = (() => {
  const controls = 'button,a,[role=button],input[type=button]';
  const form = 'form,input:not([type=hidden]):not([type=button]),textarea,select,[contenteditable=true],[role=textbox]';
  const navigation = 'nav,header,footer,main,[role=navigation],[role=main],[role=search],[role=tablist]';
  const chromeDownload = /^(?:下载\s*(?:google\s*)?chrome|下載\s*(?:google\s*)?chrome|(?:download|get|install) (?:google )?chrome|(?:télécharger|descargar|baixar|scarica) (?:google )?chrome|(?:google )?chrome (?:herunterladen|downloaden)|(?:google\s*)?chrome\s*(?:をダウンロード|다운로드))$/i;
  const chromeDecline = /^(?:不使用\s*(?:google\s*)?chrome|不使用\s*(?:google\s*)?chrome\s*瀏覽器|暂不使用(?:\s*chrome)?|暫不使用(?:\s*chrome)?|(?:don['’]t use|continue without|skip) (?:google )?chrome|no[,，]? thanks|not now|non[,，]? merci|ne pas utiliser chrome|nein[,，]? danke|chrome nicht verwenden|no[,，]? gracias|no usar chrome|(?:google\s*)?chrome\s*(?:を使用しない|は使用しない|사용 안함|사용하지 않음))$/i;
  const offer = /(?:free (?:standard )?shipping|(?:get|receive) a free |limited time|qualifying (?:order|purchase)|(?:up to |\d+[-–])?\d{1,2}\s*%\s*off|\bpromo code\b|\buse (?:the )?code\b|livraison gratuite)/i;
  const googleHost = /(^|\.)google\.(?:com|[a-z]{2}|(?:com|co)\.[a-z]{2})$/i;
  const hostIs = domain => location.hostname === domain || location.hostname.endsWith("." + domain);
  const named = el => (el.getAttribute("aria-label") || el.getAttribute("title") || el.innerText || (el.matches('input[type=button]') ? el.value : '') || el.textContent || "").trim().replace(/\s+/g, " ");
  const googleControls = controls + ',[jsaction][tabindex]';
  function dismissible(control) {
    if (!control || control.matches(':disabled,[aria-disabled=true],input[type=submit]') || (control.form && control.type !== 'button')) return false;
    if (!control.matches('a[href]')) return true;
    const href = control.getAttribute('href').trim();
    return !href || href === '#' || /^javascript:\s*(?:void\s*\(\s*0\s*\)\s*;?|;)$/i.test(href);
  }

  function googlePair(container) {
    if (!googleHost.test(location.hostname) || container.matches(navigation) || container.querySelector(navigation) ||
        container.matches('form') || container.querySelector('form,input:not([type=checkbox]):not([type=hidden]):not([type=button]),textarea,select,[contenteditable=true]')) return null;
    const text = container.innerText || "";
    if (text.length > 1900 || !/chrome/i.test(text) || !/(?:google|浏览器|瀏覽器|browser|navigateur|navegador|ブラウザ|브라우저)/i.test(text)) return null;
    const buttons = [...container.querySelectorAll(googleControls)];
    const decline = buttons.find(b => chromeDecline.test(named(b)) && dismissible(b) && globalThis.kdCssVisible(b));
    const download = buttons.find(b => chromeDownload.test(named(b)) && globalThis.kdCssVisible(b));
    return decline && download && decline !== download ? decline : null;
  }

  function candidates(root) {
    const nodes = new Set(root.querySelectorAll('.promo-bar__carousel-slide .promo-bar__text, .announcements__item, .header-promo-banner, #header-promo-banner, .block-kab-promo-banner-block .promo-banner__content, .sg_country_redirect_mod, .spicegems_cr_modal'));
    if (hostIs("guggenheim.org")) for (const n of root.querySelectorAll(".pum-overlay.pum-click-to-close")) nodes.add(n);
    if (hostIs("deviantart.com")) for (const n of root.querySelectorAll("aside")) nodes.add(n);
    if (hostIs("bilibili.com")) for (const n of root.querySelectorAll(".login-panel-popover")) nodes.add(n.closest(".v-popover") || n);
    if (googleHost.test(location.hostname)) {
      for (const button of root.querySelectorAll(googleControls)) {
        if (!chromeDecline.test(named(button))) continue;
        for (let n = button.parentElement, depth = 0; n && depth < 10; n = n.parentElement, depth++) {
          if (n === document.body || n.matches(navigation)) break;
          if (googlePair(n)) {
            // Prefer the card over its row of buttons so that verification observes the original surface.
            let card = n;
            for (let parent = n.parentElement, i = 0; parent && i < 4 && parent !== document.body; parent = parent.parentElement, i++) {
              if (!googlePair(parent)) break;
              if (parent.querySelector('input[type=checkbox]') || /(?:google.+(?:browser|浏览器|瀏覽器)|浏览器.+google)/is.test(parent.innerText)) { card = parent; break; }
            }
            nodes.add(card); break;
          }
        }
      }
    }
    return nodes;
  }

  function analyze(container, text, buttons, visible, reachable) {
    if (googleHost.test(location.hostname)) {
      const decline = googlePair(container);
      if (decline) return {category:"appPromotion", control:reachable(decline) ? decline : undefined};
    }
    if (container.querySelector(form) || container.matches(form) || container.closest("form") || container.querySelector(navigation)) return null;
    if (hostIs("guggenheim.org") && container.matches(".pum-overlay.pum-click-to-close") &&
        container.querySelector(".gugg-popup-image a.gugg-popup-link img") &&
        [[4,4],[innerWidth-5,4],[4,innerHeight-5],[innerWidth-5,innerHeight-5]].some(([x,y]) =>
          document.elementFromPoint(x,y) === container)) {
      return {category:"marketing", control:container};
    }
    if (container.matches('.sg_country_redirect_mod, .spicegems_cr_modal') &&
        /(?:outside (?:the )?u\.?s\.?|browsing your local|choose your country)/i.test(text) &&
        buttons.some(b => /^(?:select|choose) your country$/i.test(named(b)))) {
      const stay = buttons.find(b => /^stay on (?:the )?(?:u\.?s\.?|current) site$/i.test(named(b)) && dismissible(b) && visible(b) && reachable(b));
      if (stay) return {category:'regionSuggestion', control:stay};
    }
    const floating = ['fixed','sticky','absolute'].includes(getComputedStyle(container).position);
    if (hostIs("deviantart.com") && container.matches("aside") && floating && /join the world['’]s largest art community/i.test(text) &&
        buttons.some(b => /^log in$/i.test(named(b))) && buttons.some(b => /^join$/i.test(named(b))) &&
        !buttons.some(b => /^(?:(?:accept|decline|reject)(?: all)?(?: cookies)?|manage (?:cookies|preferences))$/i.test(named(b)))) {
      return {category:"accountInvitation", notice:container};
    }
    if (hostIs("bilibili.com") && container.matches(".v-popover,.login-panel-popover") &&
        (floating || container.closest(".v-popover")) && /登录后[您你]可以/.test(text) && /立即登录/.test(text) && /注册/.test(text) &&
        container.querySelector(".login-btn") && container.querySelector(".register-tip")) return {category:"accountInvitation", notice:container};
    const promo = container.matches('.promo-bar__carousel-slide .promo-bar__text, .announcements__item, .header-promo-banner, #header-promo-banner, .block-kab-promo-banner-block .promo-banner__content');
    if (!promo || text.length > 800 || !offer.test(text)) return null;
    // Checkout language can appear in an advert. Only its isolated non-form offer qualifies.
    if (/\b(?:payment method|credit card|billing address|checkout|pay now|confirm order)\b|确认订单|支付方式/i.test(text) ||
        container.closest('form,main[role=dialog],[aria-modal=true]') || container.matches(navigation) ||
        buttons.some(b => /(?:previous|next) slide|(?:pause|play) slideshow|previous|carousel|our locations|my account/i.test(named(b)))) return null;
    return {category:"marketing", notice:container, inlinePromotion:true};
  }

  function hidePromotion(node) {
    if (!node.isConnected || node.matches(navigation) || node.closest("form") || node.querySelector(navigation + "," + form)) return null;
    const value = node.style.getPropertyValue("display"), priority = node.style.getPropertyPriority("display");
    node.style.setProperty("display", "none", "important");
    const restore = () => {
      if (node.style.getPropertyValue("display") === "none" && node.style.getPropertyPriority("display") === "important")
        node.style.setProperty("display", value, priority);
    };
    if (node.getClientRects().length === 0) return restore;
    restore(); return null;
  }
  return {candidates, analyze, hidePromotion};
})();
