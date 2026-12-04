using System.IO;
using System.Drawing;
using System.Text.Json;
using System.Security.Principal;
using System.Windows.Forms;

namespace KillDialog;

internal enum Mode { Observe, Automatic, Off }

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        using var activation = CreateSessionActivation();
        bool first = SingleInstance.Run("KillDialog", () =>
        {
            Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using var iconStream = typeof(Program).Assembly.GetManifestResourceStream("KillDialog.AppIcon.ico")!;
            using var appIcon = new Icon(iconStream);
            Application.Run(new Tray(activation, appIcon));
        });
        if (!first) activation?.Set();
    }

    private static EventWaitHandle? CreateSessionActivation()
    {
        try
        {
            using var identity = WindowsIdentity.GetCurrent();
            if (identity.User is not { } user) return null;
            return new EventWaitHandle(false, EventResetMode.AutoReset, "KillDialog.ShowTray." + user.Value,
                new NamedWaitHandleOptions { CurrentSessionOnly = true, CurrentUserOnly = true });
        }
        catch (UnauthorizedAccessException) { return null; }
        catch (WaitHandleCannotBeOpenedException) { return null; }
        catch (IOException) { return null; }
    }
}

internal sealed class Tray : ApplicationContext
{
    private readonly string settings = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "KillDialog", "mode.json");
    private readonly NotifyIcon icon;
    private readonly ContextMenuStrip menu = new();
    private readonly ToolStripMenuItem status = new("观察 0 · 已关闭 0") { Enabled = false };
    private readonly List<(Mode Mode, ToolStripMenuItem Item)> modes = [];
    private readonly Monitor monitor;
    private readonly RegisteredRules registered;
    private readonly PopupCategories categories;
    private readonly ToolStripMenuItem capture = new("登记当前弹窗");

    private readonly System.Windows.Forms.Timer? activationTimer;

    internal Tray(EventWaitHandle? activation, Icon appIcon)
    {
        var mode = Mode.Observe;
        try
        {
            if (File.Exists(settings)) mode = JsonSerializer.Deserialize<Mode>(File.ReadAllText(settings));
            if (!Enum.IsDefined(mode)) mode = Mode.Observe;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { }
        registered = new RegisteredRules(Path.Combine(Path.GetDirectoryName(settings)!, "rules.json"));
        categories = new PopupCategories(Path.Combine(Path.GetDirectoryName(settings)!, "categories.json"));
        monitor = new Monitor(mode, registered, categories);
        menu.Items.Add(status);
        menu.Items.Add(new ToolStripSeparator());
        AddMode(Mode.Observe, "观察");
        AddMode(Mode.Automatic, "自动关闭");
        AddMode(Mode.Off, "停用");
        menu.Items.Add(new ToolStripSeparator());
        var categoryMenu = new ToolStripMenuItem("弹窗类别");
        foreach (var (id, label) in PopupCategories.Choices)
        {
            var item = new ToolStripMenuItem(label) { Checked = categories.Enabled(id) };
            item.Click += (_, _) => {
                try
                {
                    categories.SetEnabled(id, !categories.Enabled(id));
                    item.Checked = categories.Enabled(id);
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException)
                {
                    MessageBox.Show(e.Message, "类别设置保存失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                }
            };
            categoryMenu.DropDownItems.Add(item);
        }
        categoryMenu.DropDownItems.Add(new ToolStripSeparator());
        var fallback = new ToolStripMenuItem("用桌面规则处理浏览器网页") { Checked = categories.BrowserWebFallback };
        fallback.Click += (_, _) =>
        {
            try
            {
                categories.SetBrowserWebFallback(!categories.BrowserWebFallback);
                fallback.Checked = categories.BrowserWebFallback;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                MessageBox.Show(e.Message, "类别设置保存失败", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        };
        categoryMenu.DropDownItems.Add(fallback);
        menu.Items.Add(categoryMenu);
        menu.Items.Add(capture);
        menu.Items.Add("导入弹窗截图…", null, (_, _) => ImportScreenshot());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("退出", null, (_, _) => ExitThread());
        menu.Opening += (_, _) =>
        {
            foreach (var old in capture.DropDownItems.Cast<ToolStripItem>().ToArray()) old.Dispose();
            foreach (var candidate in monitor.Candidates)
            {
                var title = candidate.Text[0];
                var item = capture.DropDownItems.Add($"{Path.GetFileNameWithoutExtension(candidate.Executable)} · {title[..Math.Min(title.Length, 65)]}");
                item.Click += (_, _) => SaveSelection(candidate.Text, [new AppChoice(candidate.Executable)]);
            }
            if (capture.DropDownItems.Count == 0) capture.DropDownItems.Add("未检测到可登记的弹窗").Enabled = false;
            status.Text = $"已识别 {monitor.Detected} · 已关闭 {monitor.Closed}";
            foreach (var entry in modes) entry.Item.Checked = entry.Mode == monitor.Mode;
        };
        icon = new NotifyIcon { Icon = appIcon, Text = "Kill-Dialog", ContextMenuStrip = menu, Visible = true };
        if (activation is not null)
        {
            activationTimer = new System.Windows.Forms.Timer { Interval = 750 };
            activationTimer.Tick += (_, _) =>
            {
                if (activation.WaitOne(0) && !menu.Visible) menu.Show(Cursor.Position);
            };
            activationTimer.Start();
        }
        monitor.Start();
    }

    private void ImportScreenshot()
    {
        using var picker = new OpenFileDialog { Title = "导入弹窗截图", Filter = "图片|*.png;*.jpg;*.jpeg;*.bmp;*.tif;*.tiff" };
        if (picker.ShowDialog() != DialogResult.OK) return;
        try
        {
            if (ScreenshotMatcher.Choose(picker.FileName, Registration.RunningApps(), icon.Icon!) is not { } rule) return;
            registered.Save(rule);
            icon.ShowBalloonTip(2000, "Kill-Dialog", "已登记截图。", ToolTipIcon.Info);
        }
        catch (Exception e)
        {
            MessageBox.Show("无法读取截图：" + e.Message, "Kill-Dialog", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private void SaveSelection(string[] lines, AppChoice[] apps)
    {
        try
        {
            if (Registration.Choose(lines, apps, icon.Icon!) is not { } rule) return;
            registered.Save(rule);
            icon.ShowBalloonTip(2000, "Kill-Dialog", "已登记弹窗。", ToolTipIcon.Info);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException or ArgumentException)
        {
            MessageBox.Show(e.Message, "Kill-Dialog", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    private void AddMode(Mode mode, string label)
    {
        var item = new ToolStripMenuItem(label);
        item.Click += (_, _) =>
        {
            monitor.Mode = mode;
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(settings)!);
                var temporary = settings + ".tmp";
                File.WriteAllText(temporary, JsonSerializer.Serialize(mode));
                File.Move(temporary, settings, true);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                icon.ShowBalloonTip(3000, "Kill-Dialog", "模式已切换，设置保存失败。", ToolTipIcon.Warning);
            }
        };
        modes.Add((mode, item));
        menu.Items.Add(item);
    }

    protected override void ExitThreadCore()
    {
        activationTimer?.Dispose();
        monitor.Mode = Mode.Off;
        monitor.Stop();
        icon.Dispose();
        menu.Dispose();
        base.ExitThreadCore();
    }
}
