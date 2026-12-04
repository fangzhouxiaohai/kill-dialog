using System.ComponentModel;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace KillDialog;

internal static class ScreenshotMatcher
{
    internal static RegisteredRule? Choose(string file, AppChoice[] apps, Icon appIcon)
    {
        if (apps.Length == 0) throw new InvalidOperationException("请先打开需要登记的应用。");
        using var bitmap = new Bitmap(file);
        using var form = new Form { Text = "登记截图中的弹窗", Icon = appIcon, StartPosition = FormStartPosition.CenterScreen,
            ClientSize = new Size(720, 530), MinimizeBox = false };
        using var preview = new PictureBox { Image = bitmap, SizeMode = PictureBoxSizeMode.Zoom, Dock = DockStyle.Fill, Cursor = Cursors.Cross };
        var area = new TableLayoutPanel { ColumnCount = 1, RowCount = 4, Dock = DockStyle.Fill, Padding = new Padding(8) };
        area.RowStyles.Add(new RowStyle(SizeType.AutoSize)); area.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        area.RowStyles.Add(new RowStyle(SizeType.Percent, 100)); area.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        var choice = new ComboBox { Dock = DockStyle.Fill, DropDownStyle = ComboBoxStyle.DropDownList };
        choice.Items.AddRange(apps);
        var save = new Button { Text = "保存", AutoSize = true };
        var cancel = new Button { Text = "取消", AutoSize = true, DialogResult = DialogResult.Cancel };
        var buttons = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill, FlowDirection = FlowDirection.RightToLeft };
        buttons.Controls.AddRange([save, cancel]);
        area.Controls.Add(new Label { Text = "选择所属应用，在截图中框选弹窗或其中有辨识度的区域", AutoSize = true });
        area.Controls.Add(choice); area.Controls.Add(preview); area.Controls.Add(buttons);
        form.Controls.Add(area); form.AcceptButton = save; form.CancelButton = cancel;
        Rectangle selected = new(Point.Empty, bitmap.Size);
        Point? anchor = null;
        RectangleF Display()
        {
            float factor = Math.Min((float)preview.ClientSize.Width / bitmap.Width, (float)preview.ClientSize.Height / bitmap.Height);
            float w = bitmap.Width * factor, h = bitmap.Height * factor;
            return new RectangleF((preview.ClientSize.Width - w) / 2, (preview.ClientSize.Height - h) / 2, w, h);
        }
        Point Pixel(Point p)
        {
            var d = Display();
            return new Point(Math.Clamp((int)((p.X - d.X) * bitmap.Width / d.Width), 0, bitmap.Width),
                Math.Clamp((int)((p.Y - d.Y) * bitmap.Height / d.Height), 0, bitmap.Height));
        }
        preview.MouseDown += (_, e) => {
            if (e.Button != MouseButtons.Left || !Display().Contains(e.Location)) return;
            anchor = Pixel(e.Location); preview.Capture = true;
        };
        preview.MouseMove += (_, e) => {
            if (anchor is not { } a) return;
            var b = Pixel(e.Location);
            selected = Rectangle.FromLTRB(Math.Min(a.X,b.X), Math.Min(a.Y,b.Y), Math.Max(a.X,b.X), Math.Max(a.Y,b.Y));
            preview.Invalidate();
        };
        preview.MouseUp += (_, _) => { anchor = null; preview.Capture = false; };
        preview.Paint += (_, e) => {
            var d = Display();
            using var pen = new Pen(Color.DodgerBlue, 2);
            e.Graphics.DrawRectangle(pen, d.X + d.Width * selected.X / bitmap.Width, d.Y + d.Height * selected.Y / bitmap.Height,
                d.Width * selected.Width / bitmap.Width, d.Height * selected.Height / bitmap.Height);
        };
        RegisteredRule? picked = null;
        save.Click += (_, _) => {
            if (choice.SelectedItem is not AppChoice app) { MessageBox.Show(form, "请选择截图所属的应用。"); return; }
            if (selected.Width < 48 || selected.Height < 24) { MessageBox.Show(form, "请扩大截图选区。"); return; }
            var signature = new VisualSignature(selected.Width, selected.Height,
                Gray(bitmap, selected, VisualSignature.Columns, VisualSignature.Rows));
            if (!signature.Valid) { MessageBox.Show(form, "请框选含有文字或图案的弹窗区域。"); return; }
            picked = new RegisteredRule(app.Executable, [], signature);
            form.DialogResult = DialogResult.OK;
        };
        form.ShowDialog();
        return picked;
    }

    internal static bool Matches(System.Windows.Rect bounds, uint pid, VisualSignature[] signatures)
    {
        if (bounds.IsEmpty || bounds.Width < 48 || bounds.Height < 24 || bounds.Width > 4096 || bounds.Height > 3072) return false;
        var rect = Rectangle.Round(new RectangleF((float)bounds.X, (float)bounds.Y, (float)bounds.Width, (float)bounds.Height));
        if (!SystemInformation.VirtualScreen.Contains(rect)) return false;
        foreach (var fx in new[] { .1, .5, .9 })
        foreach (var fy in new[] { .1, .5, .9 })
            if (!Native.OwnsPoint(pid, rect.X + (int)(rect.Width * fx), rect.Y + (int)(rect.Height * fy))) return false;
        try
        {
            using var surface = new Bitmap(rect.Width, rect.Height, PixelFormat.Format24bppRgb);
            using (var graphics = Graphics.FromImage(surface))
                graphics.CopyFromScreen(rect.Location, Point.Empty, rect.Size);
            foreach (var fingerprint in signatures)
            {
                var fit = Math.Min((double)rect.Width / fingerprint.Width, (double)rect.Height / fingerprint.Height);
                var sizes = new HashSet<Size>();
                foreach (var scale in new[] { 1, fit, .5, 2.0/3, .75, .8, 1.25, 1.5, 2 })
                {
                    int w = (int)Math.Round(rect.Width * VisualSignature.Columns / (scale * fingerprint.Width));
                    int h = (int)Math.Round(rect.Height * VisualSignature.Rows / (scale * fingerprint.Height));
                    if (w < VisualSignature.Columns || h < VisualSignature.Rows || w > 640 || h > 480 || !sizes.Add(new Size(w,h))) continue;
                    if (fingerprint.Find(Gray(surface, new Rectangle(Point.Empty, rect.Size), w, h), w, h)) return true;
                }
            }
        }
        catch (Exception e) when (e is ExternalException or ArgumentException or Win32Exception) { }
        return false;
    }

    private static byte[] Gray(Bitmap source, Rectangle rect, int width, int height)
    {
        using var thumb = new Bitmap(width, height, PixelFormat.Format24bppRgb);
        using (var g = Graphics.FromImage(thumb))
        {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            g.DrawImage(source, new Rectangle(0, 0, width, height), rect, GraphicsUnit.Pixel);
        }
        var data = thumb.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.ReadOnly, PixelFormat.Format24bppRgb);
        try
        {
            var pixels = new byte[height * data.Stride];
            Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);
            var gray = new byte[width * height];
            for (int y = 0; y < height; y++)
            for (int x = 0; x < width; x++)
            {
                int i = y * data.Stride + x * 3;
                gray[y * width + x] = (byte)((29 * pixels[i] + 150 * pixels[i+1] + 77 * pixels[i+2]) >> 8);
            }
            return gray;
        }
        finally { thumb.UnlockBits(data); }
    }
}
