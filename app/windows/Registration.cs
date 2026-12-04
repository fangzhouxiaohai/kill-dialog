using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Windows.Forms;
namespace KillDialog;

internal sealed record PopupCandidate(string Executable, string[] Text);
internal sealed record AppChoice(string Executable)
{
    public override string ToString() => $"{Path.GetFileNameWithoutExtension(Executable)}  ·  {Executable}";
}

internal static class Registration
{
    internal static AppChoice[] RunningApps()
    {
        var choices = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var pid in Native.VisibleWindows().Select(window => window.Pid).Distinct())
        {
            try
            {
                using var process = Process.GetProcessById((int)pid);
                if (Monitor.ProtectedProcess(process.ProcessName)) continue;
                if (process.MainModule?.FileName is string path) choices.Add(path);
            }
            catch (Exception e) when (e is ArgumentException or InvalidOperationException or Win32Exception) { }
        }
        return choices.Order(StringComparer.OrdinalIgnoreCase).Select(path => new AppChoice(path)).ToArray();
    }

    internal static RegisteredRule? Choose(string[] lines, AppChoice[] apps, Icon appIcon)
    {
        if (lines.Length == 0) throw new InvalidOperationException("未找到足够长的弹窗文字。");
        if (apps.Length == 0) throw new InvalidOperationException("请先打开需要登记的应用。");
        using var form = new Form { Text = "登记弹窗", Icon = appIcon, StartPosition = FormStartPosition.CenterScreen,
            ClientSize = new Size(530, 320), MinimizeBox = false, MaximizeBox = false };
        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, Padding = new Padding(10), ColumnCount = 1, RowCount = 5 };
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        var app = new ComboBox { Dock = DockStyle.Top, DropDownStyle = ComboBoxStyle.DropDownList };
        app.Items.AddRange(apps);
        app.SelectedIndex = 0;
        app.Enabled = false;
        var list = new CheckedListBox { Dock = DockStyle.Fill, CheckOnClick = true, HorizontalScrollbar = true };
        foreach (var line in lines) list.Items.Add(line, list.Items.Count < 2);
        var save = new Button { Text = "保存", AutoSize = true };
        save.Click += (_, _) => {
            if (app.SelectedItem != null && list.CheckedItems.Count is > 0 and <= 6) form.DialogResult = DialogResult.OK;
            else MessageBox.Show(form, "请选择应用和 1 至 6 条弹窗文字。", form.Text);
        };
        var cancel = new Button { Text = "取消", AutoSize = true, DialogResult = DialogResult.Cancel };
        var buttons = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, FlowDirection = FlowDirection.RightToLeft };
        buttons.Controls.AddRange([save, cancel]);
        layout.Controls.Add(new Label { Text = "所属应用", AutoSize = true });
        layout.Controls.Add(app);
        layout.Controls.Add(new Label { Text = "匹配文字（全部出现时关闭）", AutoSize = true });
        layout.Controls.Add(list);
        layout.Controls.Add(buttons);
        form.Controls.Add(layout);
        form.AcceptButton = save;
        form.CancelButton = cancel;
        return form.ShowDialog() == DialogResult.OK && app.SelectedItem is AppChoice choice ?
            new RegisteredRule(choice.Executable, list.CheckedItems.Cast<string>().ToArray()) : null;
    }
}
