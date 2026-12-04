using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Automation;

namespace KillDialog;

internal sealed class Monitor(Mode mode, RegisteredRules registered, PopupCategories preferences)
{
    private sealed class Appearance(bool initial, bool user)
    {
        internal readonly long First = Environment.TickCount64;
        internal bool Initial = initial;
        internal bool User = user;
        internal bool Detected;
        internal bool Attempted;
        internal bool Baseline;
        internal bool BrowserPrompt;
        internal long LastScan;
    }

    private static readonly PopupPolicy policy;
    private static readonly HashSet<string> protectedProcesses = new(StringComparer.OrdinalIgnoreCase)
    {
        "consent", "logonui", "credentialuibroker", "securityhealthsystray", "securityhealthhost",
        "lsass", "winlogon", "taskmgr", "1password", "bitwarden", "keepass", "keepassxc", "lastpass"
    };

    static Monitor()
    {
        using var source = typeof(Monitor).Assembly.GetManifestResourceStream("KillDialog.Policy.json")!;
        policy = new PopupPolicy(source);
    }

    internal static bool ProtectedProcess(string name) => protectedProcesses.Contains(name);
    private readonly Dictionary<PopupCandidate, long> recentCandidates = [];
    private PopupCandidate[] candidates = [];
    internal PopupCandidate[] Candidates => Volatile.Read(ref candidates);
    private readonly List<(long Deadline, Func<bool> Gone)> pending = [];

    private readonly CancellationTokenSource stop = new();
    private readonly Dictionary<(nint, uint), Appearance> windows = [];
    private readonly Dictionary<(nint, uint, string), Appearance> panels = [];
    private volatile Mode mode = mode;
    private bool first = true;
    private int detected;
    private int closed;
    internal Mode Mode { get => mode; set => mode = value; }
    internal int Detected => Volatile.Read(ref detected);
    internal int Closed => Volatile.Read(ref closed);

    internal void Start()
    {
        var worker = new Thread(Run) { IsBackground = true, Name = "Kill-Dialog UI Automation" };
        worker.SetApartmentState(ApartmentState.MTA);
        worker.Start();
    }

    internal void Stop() => stop.Cancel();

    private void Run()
    {
        while (!stop.IsCancellationRequested)
        {
            Scan();
            if (stop.Token.WaitHandle.WaitOne(1000)) return;
        }
    }

    private void Scan()
    {
        for (var i = pending.Count - 1; i >= 0; i--)
        {
            if (VerifiedGone(pending[i].Gone)) Interlocked.Increment(ref closed);
            else if (Environment.TickCount64 < pending[i].Deadline) continue;
            pending.RemoveAt(i);
        }
        var current = Native.VisibleWindows();
        var present = current.ToHashSet();
        foreach (var key in windows.Keys.Where(key => !present.Contains(key)).ToArray()) windows.Remove(key);
        var visiblePanels = new HashSet<(nint, uint, string)>();
        foreach (var (handle, pid) in current)
        {
            var key = (handle, pid);
            if (!windows.TryGetValue(key, out var state))
                windows.Add(key, state = new Appearance(first || Mode == Mode.Off, Native.RecentInput(pid)));
            if (Mode == Mode.Off) continue;
            var popup = Native.PopupShape(handle);
            var foreground = handle == Native.GetForegroundWindow();
            var compact = Native.CompactBrowserPopup(handle);
            if (!popup && !compact && !foreground) continue;
            try
            {
                using var process = Process.GetProcessById((int)pid);
                if (ProtectedProcess(process.ProcessName)) continue;
                var executable = "";
                try { executable = process.MainModule?.FileName ?? ""; }
                catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { }
                var root = AutomationElement.FromHandle(handle);
                if (root is null) continue;
                var budget = 350;
                var browser = BrowserBubble.BrowserProcess(process.ProcessName);
                var scope = browser ? PopupScope.BrowserChrome : PopupScope.Native;
                var owned = Native.DialogWindow(handle);
                if (popup && (!browser || owned) || browser && compact)
                {
                    Inspect(root, pid, executable, state, owned,
                        () => Native.WindowGone(handle, pid), scope, explicitOnly: browser && !owned);
                    if (state.BrowserPrompt || !Native.Visible(handle)) continue;
                }
                var isolated = new HashSet<AutomationElement>();
                foreach (var (panel, explicitOnly, panelScope) in FindPanels(root, root.Current.BoundingRectangle, 0, new Budget(budget), scope, isolated))
                {
                    var panelKey = (handle, pid, string.Join(".", panel.GetRuntimeId()));
                    visiblePanels.Add(panelKey);
                    if (!panels.TryGetValue(panelKey, out var panelState))
                        panels.Add(panelKey, panelState = new Appearance(first || state.Initial && !state.Baseline, Native.RecentInput(pid)));
                    Inspect(panel, pid, executable, panelState, panel.Current.ControlType == ControlType.Window,
                        () => Native.WindowGone(handle, pid) || (Native.Visible(handle) && !Available(panel)), panelScope, explicitOnly);
                    if (panelState.BrowserPrompt) isolated.Add(panel);
                }
                state.Baseline = true;
            }
            catch (Exception e) when (e is ElementNotAvailableException or COMException or InvalidOperationException or ArgumentException or System.ComponentModel.Win32Exception) { }
        }
        foreach (var key in panels.Keys.Where(key => !visiblePanels.Contains(key) &&
                 (!present.Contains((key.Item1, key.Item2)) || key.Item1 == Native.GetForegroundWindow())).ToArray())
            panels.Remove(key);
        foreach (var stale in recentCandidates.Where(c => Environment.TickCount64 - c.Value > 15000).Select(c => c.Key).ToArray())
            recentCandidates.Remove(stale);
        Volatile.Write(ref candidates, recentCandidates.OrderByDescending(c => c.Value).Select(c => c.Key).Take(50).ToArray());
        first = false;
    }

    private sealed class Budget(int remaining)
    {
        internal int Remaining = remaining;
    }

    private static IEnumerable<(AutomationElement, bool, PopupScope)> FindPanels(AutomationElement element, System.Windows.Rect host,
                                                                                 int depth, Budget budget, PopupScope scope, HashSet<AutomationElement> isolated)
    {
        if (depth > 18 || budget.Remaining-- <= 0) yield break;
        var info = element.Current;
        if (info.IsOffscreen) yield break;
        if (DocumentBoundary(info))
        {
            var provider = info.FrameworkId.Contains("Chrome", StringComparison.OrdinalIgnoreCase) ||
                info.FrameworkId.Contains("Mozilla", StringComparison.OrdinalIgnoreCase) ||
                info.ClassName.Contains("WebView", StringComparison.OrdinalIgnoreCase) ||
                info.ClassName.Contains("RenderWidgetHost", StringComparison.OrdinalIgnoreCase) ||
                info.ClassName.Equals("MozillaContentWindowClass", StringComparison.OrdinalIgnoreCase);
            if (PopupRouting.InsideDocument(scope, provider) is not { } inside) yield break;
            if (scope != inside) budget = new Budget(450);
            scope = inside;
        }
        var container = info.ControlType == ControlType.Pane || info.ControlType == ControlType.Group ||
            info.ControlType == ControlType.Custom;
        var sizeableChromeContainer = scope == PopupScope.BrowserChrome &&
            info.BoundingRectangle.Width * info.BoundingRectangle.Height > host.Width * host.Height * .80;
        if (depth > 0 && !sizeableChromeContainer && (info.ControlType == ControlType.Window || info.ControlType == ControlType.ToolTip ||
            (container && (panelIDs.Any(id => info.AutomationId.Contains(id, StringComparison.OrdinalIgnoreCase)) ||
                scope == PopupScope.BrowserChrome && (info.ClassName.Contains("Bubble", StringComparison.OrdinalIgnoreCase) ||
                    info.AutomationId.Contains("Bubble", StringComparison.OrdinalIgnoreCase)) ||
                ariaRole != null && element.GetCurrentPropertyValue(ariaRole) is string role &&
                    (role == "dialog" || role == "alertdialog" || role == "tooltip")))))
        {
            yield return (element, false, scope);
            if (isolated.Contains(element) || scope == PopupScope.WebPage || scope == PopupScope.EmbeddedWeb) yield break;
        }
        else if (container && depth > 0 && depth < 8)
        {
            var bounds = info.BoundingRectangle;
            if (bounds.Width >= 80 && bounds.Height >= 36 && bounds.Width * bounds.Height < host.Width * host.Height * .7 &&
                element.FindFirst(TreeScope.Children, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button)) != null)
            {
                yield return (element, true, scope);
                if (isolated.Contains(element)) yield break;
            }
        }
        var walker = TreeWalker.ControlViewWalker;
        for (var child = walker.GetLastChild(element); child != null && budget.Remaining > 0; child = walker.GetPreviousSibling(child))
            foreach (var panel in FindPanels(child, host, depth + 1, budget, scope, isolated)) yield return panel;
    }

    private static bool DocumentBoundary(AutomationElement.AutomationElementInformation info) =>
        info.ControlType == ControlType.Document || info.ClassName.StartsWith("Chrome_RenderWidgetHost", StringComparison.OrdinalIgnoreCase) ||
        info.ClassName.Equals("MozillaContentWindowClass", StringComparison.OrdinalIgnoreCase);

    private static readonly AutomationProperty? ariaRole = AutomationProperty.LookupById(30101);
    private static readonly string[] panelIDs = ["dialog", "tour", "coachmark", "popup", "popover", "flyout", "toast", "teachingtip", "infobar", "overlay"];

    private static bool Available(AutomationElement element)
    {
        try { return !element.Current.IsOffscreen; }
        catch (ElementNotAvailableException) { return false; }
    }

    private static bool VerifiedGone(Func<bool> check)
    {
        try { return check(); }
        catch (Exception e) when (e is COMException or InvalidOperationException or ElementNotAvailableException) { return false; }
    }

    private void Inspect(AutomationElement element, uint pid, string executable, Appearance state,
                         bool canCloseWindow, Func<bool> dismissed, PopupScope scope, bool explicitOnly = false)
    {
        var now = Environment.TickCount64;
        if (state.Attempted || (now - state.First > 6000 && now - state.LastScan < 2500)) return;
        state.LastScan = now;
        var controls = new List<AutomationElement>();
        var summary = new PanelContent();
        Collect(element, summary, controls, 0, new Budget(180));
        if (summary.ContainsDocument) { state.BrowserPrompt = false; return; }
        var text = summary.Text;
        var content = string.Join(" ", text);
        var identity = element.Current.AutomationId + " " + element.Current.ClassName;
        var bubble = BrowserBubble.Identify(scope, identity, summary, policy.Protected);
        state.BrowserPrompt = bubble.Id != null;
        if (summary.Editing || bubble.Id != null && (!preferences.Enabled(bubble.Id) || !bubble.Verified)) return;
        if (bubble.Id == null && (summary.HasPassword || policy.Protected.IsMatch(content))) return;
        var category = bubble.Id ?? policy.Classify(content);
        var close = bubble.Id == null ? controls.FirstOrDefault() :
            controls.FirstOrDefault(button => BrowserBubble.SafeClose(button.Current.Name));
        var windowClose = scope == PopupScope.Native && canCloseWindow && element.TryGetCurrentPattern(WindowPattern.Pattern, out var pattern)
            ? pattern as WindowPattern : null;
        if (category == "cookieConsent")
        {
            close = controls.FirstOrDefault(button => IsNeutralClose(button.Current.Name.Trim()));
            windowClose = null;
        }
        if (bubble.Id == null && !string.IsNullOrEmpty(executable) && (close != null || windowClose != null))
        {
            var lines = text.Where(t => !policy.Dismiss.Contains(t.Trim()) && RegisteredRule.Distinctive(t)).Distinct().Take(40).ToArray();
            if (lines.Length > 0)
            {
                var candidate = recentCandidates.Keys.FirstOrDefault(c => c.Executable == executable && c.Text.SequenceEqual(lines))
                    ?? new PopupCandidate(executable, lines);
                recentCandidates[candidate] = now;
            }
        }
        var picked = bubble.Id == null && registered.Matches(executable, text);
        if (bubble.Id == null && !picked && (close != null || windowClose != null))
        {
            var images = registered.Images(executable);
            if (images.Length > 0) picked = ScreenshotMatcher.Matches(element.Current.BoundingRectangle, pid, images);
        }
        if (!preferences.Allows(scope, category, picked) || !picked && explicitOnly && bubble.Id == null) return;
        if (!state.Detected) { state.Detected = true; Interlocked.Increment(ref detected); }
        if ((!picked && bubble.Id == null && (state.User || state.Initial) && now - state.First < 2000) || Native.RecentInput(pid) || Mode != Mode.Automatic ||
            stop.IsCancellationRequested || (close is null && windowClose is null)) return;
        if (bubble.Id != null)
        {
            var current = new PanelContent();
            var buttons = new List<AutomationElement>();
            Collect(element, current, buttons, 0, new Budget(180));
            var recheck = BrowserBubble.Identify(scope, identity, current, policy.Protected);
            if (recheck != bubble || close == null ||
                !buttons.Any(button => Automation.Compare(close, button) && BrowserBubble.SafeClose(button.Current.Name))) return;
        }
        if (Mode != Mode.Automatic || !preferences.Allows(scope, category, picked) || Native.RecentInput(pid)) return;
        state.Attempted = true;
        try
        {
            if (close?.GetCurrentPattern(InvokePattern.Pattern) is InvokePattern invoke) invoke.Invoke();
            else windowClose?.Close();
        }
        catch (Exception e) when (e is ElementNotAvailableException or COMException or InvalidOperationException) { }
        // Providers can invalidate the element before returning from Invoke/Close.
        if (VerifiedGone(dismissed)) Interlocked.Increment(ref closed);
        else pending.Add((Environment.TickCount64 + 5000, dismissed));
    }

    private static bool IsNeutralClose(string name) =>
        name.StartsWith("close", StringComparison.OrdinalIgnoreCase) || name.StartsWith("关闭") ||
        name.Equals("dismiss", StringComparison.OrdinalIgnoreCase) || name is "×" or "✕" or "✖" or "x";

    private static void Collect(AutomationElement element, PanelContent panel, List<AutomationElement> controls, int depth, Budget budget)
    {
        if (depth > 10 || budget.Remaining-- <= 0) return;
        var info = element.Current;
        if (DocumentBoundary(info)) { panel.ContainsDocument = true; return; }
        if (info.ControlType == ControlType.TitleBar || info.IsOffscreen) return;
        if (info.IsPassword || info.ControlType == ControlType.Edit || info.ControlType == ControlType.ComboBox)
        {
            panel.HasPassword |= info.IsPassword;
            panel.Editing |= info.HasKeyboardFocus;
            if (info.ControlType == ControlType.ComboBox) panel.Combos++; else panel.Edits++;
            return;
        }
        var name = info.Name.Trim();
        if (name.Length > 0)
        {
            name = name[..Math.Min(name.Length, 500)];
            panel.Text.Add(name);
            if (depth == 0 || info.ControlType == ControlType.Text) panel.Captions.Add(name);
        }
        if (info.ControlType == ControlType.TabItem) panel.Tabs++;
        if (info.ControlType == ControlType.Button && info.IsEnabled &&
            element.TryGetCurrentPattern(InvokePattern.Pattern, out _))
        {
            panel.Buttons.Add(name);
            if (policy.Dismiss.Contains(name) || BrowserBubble.SafeClose(name))
            {
                if (IsNeutralClose(name)) controls.Insert(0, element);
                else controls.Add(element);
            }
        }
        var walker = TreeWalker.ControlViewWalker;
        for (var child = walker.GetFirstChild(element); child != null && budget.Remaining > 0; child = walker.GetNextSibling(child))
            Collect(child, panel, controls, depth + 1, budget);
    }
}
