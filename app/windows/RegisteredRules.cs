using System.IO;
using System.Text;
using System.Text.Json;

namespace KillDialog;

internal sealed record RegisteredRule(string Executable, string[] Anchors, VisualSignature? Image = null)
{
    internal static string Normalize(string text) => string.Concat(text.Normalize(NormalizationForm.FormKC)
        .Where(char.IsLetterOrDigit)).ToLowerInvariant();

    internal static bool Distinctive(string text)
    {
        var normalized = Normalize(text);
        return normalized.Length >= (normalized.Any(c => c >= '\u3400' && c <= '\u9fff') ? 6 : 14);
    }

    internal bool Matches(string executable, IEnumerable<string> text)
    {
        if (string.IsNullOrEmpty(executable) || !StringComparer.OrdinalIgnoreCase.Equals(Executable, executable) ||
            Anchors is not { Length: > 0 and <= 6 }) return false;
        var content = Normalize(string.Concat(text));
        return Anchors.All(anchor => !string.IsNullOrWhiteSpace(anchor) && Distinctive(anchor) &&
            content.Contains(Normalize(anchor), StringComparison.Ordinal));
    }
}

internal sealed class RegisteredRules
{
    private readonly string path;
    private RegisteredRule[] rules = [];
    internal RegisteredRules(string path)
    {
        this.path = path;
        try { if (File.Exists(path)) rules = JsonSerializer.Deserialize<RegisteredRule[]>(File.ReadAllText(path)) ?? []; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { }
    }

    internal bool Matches(string executable, IEnumerable<string> text) =>
        Volatile.Read(ref rules).Any(rule => rule?.Matches(executable, text) == true);

    internal VisualSignature[] Images(string executable) => Volatile.Read(ref rules)
        .Where(r => r?.Image is { Valid: true } && StringComparer.OrdinalIgnoreCase.Equals(r.Executable, executable))
        .Select(r => r.Image!).ToArray();

    internal void Save(RegisteredRule rule)
    {
        if (string.IsNullOrWhiteSpace(rule.Executable) || (rule.Image?.Valid != true && !rule.Matches(rule.Executable, rule.Anchors)))
            throw new ArgumentException("请选择有辨识度的弹窗文字。");
        var next = rules.Where(r => r != null && !(StringComparer.OrdinalIgnoreCase.Equals(r.Executable, rule.Executable) &&
            (r.Image == null && rule.Image == null || r.Image != null && rule.Image != null && r.Image.Gray.SequenceEqual(rule.Image.Gray)) &&
            r.Anchors != null && r.Anchors.Select(RegisteredRule.Normalize).SequenceEqual(rule.Anchors.Select(RegisteredRule.Normalize)))).Append(rule).ToArray();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var tmp = path + ".tmp";
        File.WriteAllText(tmp, JsonSerializer.Serialize(next));
        File.Move(tmp, path, true);
        Volatile.Write(ref rules, next);
    }
}
