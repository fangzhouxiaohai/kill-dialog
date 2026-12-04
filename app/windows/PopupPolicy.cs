using System.IO;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace KillDialog;

internal sealed class PopupCategories
{
    internal static readonly (string Id, string Label)[] Choices = [
        ("browserTranslation", "收起已弹出的浏览器翻译提示"), ("browserSavePassword", "收起已弹出的密码保存或更新提示"),
        ("browserPromotion", "设为默认浏览器推荐"), ("cookieConsent", "Cookie 隐私提示"),
        ("newsletterSignup", "邮件订阅"), ("regionSuggestion", "网站地区和语言建议"),
        ("notificationAsk", "通知邀请"), ("appPromotion", "应用下载推广"),
        ("accountInvitation", "登录或注册邀请"), ("membershipUpsell", "会员升级"), ("surveyFeedback", "问卷和评分"),
        ("proactiveChat", "主动客服"), ("onboardingTour", "引导和教程"), ("marketing", "营销广告")
    ];

    private static readonly string[] optIn = ["browserTranslation", "browserSavePassword"];
    private sealed record Settings(HashSet<string> Disabled, bool BrowserWebFallback, int Version = 0);
    private readonly string path;
    private Settings settings = new(new HashSet<string>(optIn), false, 1);
    internal PopupCategories(string path)
    {
        this.path = path;
        try
        {
            if (!File.Exists(path)) return;
            using var document = JsonDocument.Parse(File.ReadAllText(path));
            if (document.RootElement.ValueKind == JsonValueKind.Array)
                settings = new(new HashSet<string>((document.RootElement.Deserialize<HashSet<string>>() ?? []).Concat(optIn)), false, 1);
            else if (document.RootElement.Deserialize<Settings>() is { Disabled: not null } saved)
                settings = saved.Version < 1 ? saved with { Disabled = new HashSet<string>(saved.Disabled.Concat(optIn)), Version = 1 } : saved;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { }
    }

    internal bool Enabled(string id) => !Volatile.Read(ref settings).Disabled.Contains(id);
    internal bool BrowserWebFallback => Volatile.Read(ref settings).BrowserWebFallback;

    internal bool Allows(PopupScope scope, string? category, bool registeredMatch)
    {
        if (scope == PopupScope.BrowserChrome && category is "browserTranslation" or "browserSavePassword" or "browserPromotion")
            return Enabled(category);
        if (registeredMatch) return true;
        return category != null && Enabled(category) && scope != PopupScope.BrowserChrome &&
            (scope != PopupScope.WebPage || BrowserWebFallback);
    }

    internal void SetEnabled(string id, bool enabled)
    {
        var current = Volatile.Read(ref settings);
        var next = new HashSet<string>(current.Disabled, StringComparer.Ordinal);
        if (enabled) next.Remove(id); else next.Add(id);
        Write(current with { Disabled = next });
    }

    internal void SetBrowserWebFallback(bool enabled) => Write(Volatile.Read(ref settings) with { BrowserWebFallback = enabled });

    private void Write(Settings next)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = path + ".tmp";
        File.WriteAllText(temporary, JsonSerializer.Serialize(next));
        File.Move(temporary, path, true);
        Volatile.Write(ref settings, next);
    }
}

internal sealed class PopupPolicy
{
    private sealed record Source(Dictionary<string, string> Categories, string ProtectedText, string[] DismissLabels);
    private const RegexOptions Options = RegexOptions.IgnoreCase | RegexOptions.CultureInvariant;
    private readonly (string Id, Regex Pattern)[] categories;
    internal readonly Regex Protected;
    internal readonly HashSet<string> Dismiss;

    internal PopupPolicy(Stream source)
    {
        var policy = JsonSerializer.Deserialize<Source>(source, new JsonSerializerOptions { PropertyNameCaseInsensitive = true })!;
        Protected = new Regex(policy.ProtectedText, Options);
        Dismiss = new HashSet<string>(policy.DismissLabels, StringComparer.OrdinalIgnoreCase);
        categories = PopupCategories.Choices.Where(c => policy.Categories.ContainsKey(c.Id))
            .Select(c => (c.Id, new Regex(policy.Categories[c.Id], Options))).ToArray();
    }

    internal string? Classify(string content)
    {
        foreach (var entry in categories)
            if (entry.Pattern.IsMatch(content)) return entry.Id;
        return null;
    }
}
