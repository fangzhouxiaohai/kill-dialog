using System.Text.RegularExpressions;

namespace KillDialog;

internal enum PopupScope { Native, BrowserChrome, WebPage, EmbeddedWeb }

internal static class PopupRouting
{
    internal static PopupScope? InsideDocument(PopupScope parent, bool webProvider) => parent switch
    {
        PopupScope.BrowserChrome or PopupScope.WebPage => PopupScope.WebPage,
        PopupScope.EmbeddedWeb => PopupScope.EmbeddedWeb,
        _ => webProvider ? PopupScope.EmbeddedWeb : null
    };
}

internal sealed class PanelContent
{
    internal readonly List<string> Text = [];
    internal readonly List<string> Buttons = [];
    internal readonly List<string> Captions = [];
    internal bool ContainsDocument;
    internal bool HasPassword;
    internal bool Editing;
    internal int Edits, Combos, Tabs;
}

internal static class BrowserBubble
{
    private static readonly HashSet<string> browsers = new(StringComparer.OrdinalIgnoreCase) {
        "chrome", "msedge", "brave", "chromium", "firefox", "vivaldi", "opera", "arc", "librewolf",
        "waterfox", "floorp", "qqbrowser", "360chrome", "360se", "360chromex"
    };
    internal static bool BrowserProcess(string name) => browsers.Contains(name);

    private const RegexOptions Opt = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
    private static readonly Regex translateTitle = new(
        @"^(?:translate (?:this |the )?(?:page|webpage)(?: (?:from|to) .{1,30})?|google translate|translate from .{1,35}|翻译(?:此|该|这个)?(?:页面|网页)|要(?:将|把)(?:此|该|这个)?(?:页面|网页)翻译成.{1,20}(?:吗)?)\s*[?？]?$", Opt);
    private static readonly Regex passwordTitle = new(
        @"^(?:(?:want to |would you like to )?(?:save|update) (?:this |the |your )?password(?: (?:in|to|for) .{1,65})?|(?:是否|要|想要|想|希望)?(?:保存|更新)(?:此|该|这个|您的|你的)?密码(?:吗)?)\s*[?？]?$", Opt);
    private static readonly Regex defaultTitle = new(
        @"^(?:(?:make|set) (?:google chrome|chrome|microsoft edge|brave|firefox|opera|vivaldi) (?:as )?your default browser|(?:google chrome|chrome|microsoft edge|brave|firefox|opera|vivaldi) (?:is not|isn.t) your default browser|(?:将|把)?(?:google chrome|chrome|microsoft edge|edge|brave|firefox|opera|vivaldi)\s*(?:设为|设置为|不是)(?:你|您)?的?默认浏览器)\s*[.。?？!]?$", Opt);
    private static readonly Regex accountOrPayment = new(
        @"\b(?:sign[ -]?in|log[ -]?in|passkey|verify (?:your|account)|authenticate|one[- ]time|verification code|enter (?:your |current )?password|checkout|payment|credit card|change password|reset password|windows hello)\b|登录|登入|身份验证|验证您的|验证码|输入.{0,4}密码|支付|结账|付款|重置密码|修改密码", Opt);
    private static readonly Regex neutralClose = new(
        @"^(?:close(?: (?:dialog|bubble|popup|translation|translate|password prompt|this prompt))?|dismiss(?: (?:dialog|prompt))?|not now|maybe later|no[,]? thanks|close button|关闭(?:按钮|提示|弹窗|翻译|对话框)?|暂不|稍后(?:再说)?|以后再说|不用了|[×✕✖x])$", Opt);
    internal static bool SafeClose(string title) => neutralClose.IsMatch(title.Trim());

    // Only non-editable accessibility names are passed in. Return the category even when its action is unavailable,
    // so a disabled or unverified browser prompt cannot fall through to a generic marketing matcher.
    internal static (string? Id, bool Verified) Identify(PopupScope scope, string identity, PanelContent panel, Regex protectedText)
    {
        if (scope != PopupScope.BrowserChrome || panel.ContainsDocument) return (null, false);
        bool hasClass(string fragment) => identity.Contains(fragment, StringComparison.OrdinalIgnoreCase);
        bool caption(Regex match) => panel.Captions.Any(s => match.IsMatch(s.Trim()));
        bool hasButton(params string[] labels) => panel.Buttons.Any(s => labels.Contains(s.Trim(), StringComparer.OrdinalIgnoreCase));
        var password = caption(passwordTitle) || hasClass("PasswordSaveUpdate");
        var translation = caption(translateTitle) || hasClass("TranslateBubble");
        var promotion = caption(defaultTitle) || hasClass("DefaultBrowserPrompt") || hasClass("DefaultBrowserBubble");
        var category = password ? "browserSavePassword" : translation ? "browserTranslation" : promotion ? "browserPromotion" : null;
        if (category == null) return (null, false);
        var context = string.Join(" ", panel.Text.Where(s => !passwordTitle.IsMatch(s.Trim())));
        if (panel.Editing || protectedText.IsMatch(context) || accountOrPayment.IsMatch(context) || !panel.Buttons.Any(SafeClose))
            return (category, false);
        var verified = category switch
        {
            "browserSavePassword" => hasButton("save", "save password", "update", "update password", "保存", "保存密码", "更新", "更新密码")
                && (panel.HasPassword || panel.Edits > 0 || hasClass("PasswordSaveUpdate") ||
                    hasButton("show password", "reveal password", "显示密码")),
            "browserTranslation" => !panel.HasPassword && panel.Edits == 0 &&
                (panel.Tabs >= 2 || panel.Combos >= 2 || hasButton("Translate", "Translate page", "翻译", "翻译页面") &&
                    (panel.Combos > 0 || hasClass("TranslateBubble") || panel.Text.Any(s =>
                        s.Contains("always translate", StringComparison.OrdinalIgnoreCase) || s.Contains("始终翻译")))),
            _ => !panel.HasPassword && panel.Edits == 0 && hasButton("set as default", "make default", "set default", "设为默认", "设为默认浏览器", "设置为默认浏览器")
        };
        return (category, verified);
    }
}
