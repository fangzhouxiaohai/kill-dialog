using KillDialog;

internal static class BrowserChecks
{
    internal static int Run(string directory)
    {
        using var source = typeof(BrowserChecks).Assembly.GetManifestResourceStream("KillDialog.Policy.json")!;
        var policy = new PopupPolicy(source);
        var count = 0;
        void Check(bool result, string label)
        {
            if (!result) throw new Exception(label);
            count++;
        }
        PanelContent Panel(string caption, params string[] buttons)
        {
            var p = new PanelContent();
            p.Text.Add(caption); p.Captions.Add(caption); p.Text.AddRange(buttons); p.Buttons.AddRange(buttons);
            return p;
        }
        (string?, bool) Bubble(PanelContent panel, PopupScope scope = PopupScope.BrowserChrome, string id = "") =>
            BrowserBubble.Identify(scope, id, panel, policy.Protected);
        var translation = Panel("Translate this page?", "Close", "More options");
        translation.Tabs = 2;
        Check(Bubble(translation) == ("browserTranslation", true), "Chrome native translation tab structure");
        Check(Bubble(translation, PopupScope.WebPage) == (null, false), "website recreating browser UI");
        Check(Bubble(translation, PopupScope.Native) == (null, false), "non-browser app");
        var edge = Panel("Translate page from German?", "Translate", "Not now");
        edge.Combos = 1;
        Check(Bubble(edge) == ("browserTranslation", true), "Edge translation with language selector");
        var simplified = Panel("翻译此网页？", "翻译", "关闭"); simplified.Combos = 1;
        Check(Bubble(simplified) == ("browserTranslation", true), "Chinese translation");
        Check(Bubble(Panel("Translate this page?", "Close")) == ("browserTranslation", false), "missing language controls");
        translation.ContainsDocument = true;
        Check(Bubble(translation) == (null, false), "browser-level group owning web document");
        var save = Panel("Save password?", "Save", "Never", "Close"); save.HasPassword = true;
        Check(Bubble(save) == ("browserSavePassword", true), "Chrome save bubble including masked input");
        var update = Panel("Update password?", "Update", "Not now"); update.Edits = 1;
        Check(Bubble(update) == ("browserSavePassword", true), "Edge update with transient dismissal");
        var chinese = Panel("是否保存密码？", "保存", "关闭"); chinese.HasPassword = true;
        Check(Bubble(chinese) == ("browserSavePassword", true), "Chinese prompt despite generic save confirmation protection");
        var unsafeSave = Panel("Save password?", "Save", "Never"); unsafeSave.HasPassword = true;
        Check(Bubble(unsafeSave) == ("browserSavePassword", false), "only persistent or affirmative choices");
        Check(!BrowserBubble.SafeClose("Never") && !BrowserBubble.SafeClose("Never translate this language") &&
            !BrowserBubble.SafeClose("Save") && !BrowserBubble.SafeClose("Block"), "safe button allowlist");
        save.Editing = true;
        Check(Bubble(save) == ("browserSavePassword", false), "user editing password bubble");
        save.Editing = false; save.Text.Add("Verification code");
        Check(Bubble(save) == ("browserSavePassword", false), "account verification");
        save.Text[^1] = "Payment";
        Check(Bubble(save) == ("browserSavePassword", false), "checkout");
        Check(Bubble(Panel("Sign in", "Save", "Close")) == (null, false), "ordinary login");
        var promo = Panel("Make Google Chrome your default browser", "Set as default", "No thanks");
        Check(Bubble(promo) == ("browserPromotion", true), "default browser promotion");
        Check(Bubble(promo, PopupScope.WebPage) == (null, false), "page promotion is not a browser bubble");
        Check(BrowserBubble.BrowserProcess("msedge") && !BrowserBubble.BrowserProcess("msedgewebview2"), "native browser process scope");
        foreach (var notice in new[] { "Nous utilisons des cookies.", "Wir verwenden Cookies.", "このウェブサイトではCookieを使用します。" })
            Check(policy.Classify(notice) == "cookieConsent", "localized cookie notice: " + notice);
        Check(policy.Classify("Cookie recipe with chocolate chips") == null, "ordinary recipe is not a consent notice");
        var optionsFile = Path.Combine(directory, "categories.json");
        var choices = new PopupCategories(optionsFile);
        var samples = new Dictionary<string,string> {
            ["cookieConsent"] = "We use cookies", ["newsletterSignup"] = "Join our newsletter for a special offer",
            ["regionSuggestion"] = "Switch to your local store", ["notificationAsk"] = "Turn on notifications",
            ["appPromotion"] = "Get the app", ["membershipUpsell"] = "Upgrade to Premium",
            ["surveyFeedback"] = "Rate this app", ["proactiveChat"] = "Chat with us",
            ["onboardingTour"] = "Take the product tour", ["marketing"] = "Limited-time offer"
        };
        foreach (var (id, label) in PopupCategories.Choices)
        {
            bool Default(string category) => category is not ("browserTranslation" or "browserSavePassword");
            Check(choices.Enabled(id) == Default(id), label + " default");
            choices.SetEnabled(id, false);
            Check(!new PopupCategories(optionsFile).Enabled(id) && PopupCategories.Choices.All(entry => entry.Id == id || choices.Enabled(entry.Id) == Default(entry.Id)),
                label + " persisted independent switch");
            if (samples.TryGetValue(id, out var sample))
                Check(policy.Classify(sample) == id && !choices.Enabled(policy.Classify(sample)!), label + " classified before switch");
            choices.SetEnabled(id, true);
            Check(new PopupCategories(optionsFile).Enabled(id), label + " re-enabled");
            choices.SetEnabled(id, Default(id));
        }
        Check(!choices.BrowserWebFallback && !choices.Allows(PopupScope.WebPage, "marketing", false), "normal web belongs to extension by default");
        Check(choices.Allows(PopupScope.EmbeddedWeb, "marketing", false), "embedded client follows desktop categories");
        Check(choices.Allows(PopupScope.BrowserChrome, "browserPromotion", false) && choices.Allows(PopupScope.Native, "marketing", false),
            "native browser and native app independent of web fallback");
        Check(choices.Allows(PopupScope.WebPage, null, true), "explicit screenshot still processes selected web popup");
        Check(PopupRouting.InsideDocument(PopupScope.BrowserChrome, false) == PopupScope.WebPage &&
            PopupRouting.InsideDocument(PopupScope.WebPage, false) == PopupScope.WebPage, "browser document and nested iframe cannot become browser chrome");
        Check(PopupRouting.InsideDocument(PopupScope.Native, false) == null &&
            PopupRouting.InsideDocument(PopupScope.Native, true) == PopupScope.EmbeddedWeb, "embedded HTML scoped separately from native document");
        Check(Bubble(edge, PopupScope.EmbeddedWeb) == (null, false), "embedded app cannot impersonate real browser translation prompt");
        choices.SetBrowserWebFallback(true);
        Check(new PopupCategories(optionsFile).Allows(PopupScope.WebPage, "marketing", false), "desktop web fallback persists");
        choices.SetEnabled("marketing", false);
        Check(!choices.Allows(PopupScope.WebPage, "marketing", false) && !choices.Allows(PopupScope.EmbeddedWeb, "marketing", false) &&
            choices.Allows(PopupScope.WebPage, "onboardingTour", false), "enabled fallback obeys each category");
        choices.SetBrowserWebFallback(false);
        Check(!new PopupCategories(optionsFile).BrowserWebFallback, "can turn fallback back off");
        Check(!choices.Allows(PopupScope.BrowserChrome, "browserTranslation", false) &&
            !choices.Allows(PopupScope.BrowserChrome, "browserSavePassword", true), "known native bubbles require opt-in even with another rule");
        choices.SetEnabled("browserTranslation", true);
        Check(new PopupCategories(optionsFile).Allows(PopupScope.BrowserChrome, "browserTranslation", false) &&
            !choices.Allows(PopupScope.BrowserChrome, "browserSavePassword", false), "translation opt-in persists independently of password");
        Check(!choices.Allows(PopupScope.BrowserChrome, "newsletterSignup", false), "browser chrome never inherits ordinary marketing classification");
        File.WriteAllText(optionsFile, """["newsletterSignup"]""");
        var legacy = new PopupCategories(optionsFile);
        Check(!legacy.Enabled("newsletterSignup") && !legacy.Enabled("browserTranslation") && !legacy.Enabled("browserSavePassword") &&
            !legacy.BrowserWebFallback && legacy.Enabled("marketing"), "legacy disabled array migration");
        File.WriteAllText(optionsFile, """{"Disabled":["marketing"],"BrowserWebFallback":true}""");
        legacy = new PopupCategories(optionsFile);
        Check(!legacy.Enabled("marketing") && legacy.BrowserWebFallback && !legacy.Enabled("browserSavePassword"), "unversioned settings migration");
        return count;
    }
}
