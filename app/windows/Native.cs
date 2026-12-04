using System.Runtime.InteropServices;

namespace KillDialog;

internal static class Native
{
    private delegate bool EnumProc(nint hwnd, nint data);

    [StructLayout(LayoutKind.Sequential)]
    internal struct Rect { internal int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct LastInput { internal uint Size, Time; }

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumProc callback, nint data);
    [DllImport("user32.dll")]
    internal static extern bool IsWindowVisible(nint hwnd);
    [DllImport("user32.dll")]
    private static extern bool IsIconic(nint hwnd);
    [DllImport("user32.dll")]
    internal static extern bool GetWindowRect(nint hwnd, out Rect rect);
    [DllImport("user32.dll")]
    internal static extern nint GetWindow(nint hwnd, uint command);
    [DllImport("user32.dll")]
    internal static extern nint GetForegroundWindow();
    [DllImport("user32.dll")]
    internal static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")]
    private static extern nint GetWindowLongPtr(nint hwnd, int index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(nint hwnd, System.Text.StringBuilder text, int capacity);
    [DllImport("user32.dll")]
    private static extern bool GetLastInputInfo(ref LastInput value);
    [DllImport("dwmapi.dll")]
    private static extern int DwmGetWindowAttribute(nint hwnd, uint attribute, out int value, int size);

    internal static List<(nint Handle, uint Pid)> VisibleWindows()
    {
        var result = new List<(nint, uint)>();
        EnumWindows((handle, _) =>
        {
            if (Visible(handle))
            {
                GetWindowThreadProcessId(handle, out var pid);
                if (pid > 0 && pid != Environment.ProcessId) result.Add((handle, pid));
            }
            return true;
        }, 0);
        return result;
    }

    internal static bool Visible(nint handle) =>
        IsWindowVisible(handle) && !IsIconic(handle) &&
        (DwmGetWindowAttribute(handle, 14, out var cloaked, sizeof(int)) != 0 || cloaked == 0) &&
        GetWindowRect(handle, out var r) && r.Right - r.Left > 35 && r.Bottom - r.Top > 25;

    internal static bool PopupShape(nint handle)
    {
        const long popup = 0x80000000;
        const long topmost = 0x8;
        const long toolWindow = 0x80;
        var style = GetWindowLongPtr(handle, -16).ToInt64();
        var extended = GetWindowLongPtr(handle, -20).ToInt64();
        var name = new System.Text.StringBuilder(128);
        GetClassName(handle, name, name.Capacity);
        return name.ToString() == "#32770" || (extended & (topmost | toolWindow)) != 0 ||
            ((style & popup) != 0 && GetWindow(handle, 4) != 0);
    }

    [DllImport("user32.dll")]
    private static extern nint WindowFromPoint(System.Drawing.Point point);
    internal static bool OwnsPoint(uint pid, int x, int y) =>
        GetWindowThreadProcessId(WindowFromPoint(new System.Drawing.Point(x, y)), out var owner) != 0 && owner == pid;

    internal static bool WindowGone(nint handle, uint expectedPid) =>
        GetWindowThreadProcessId(handle, out var pid) == 0 || pid != expectedPid || !IsWindowVisible(handle);

    internal static bool CompactBrowserPopup(nint handle)
    {
        const long popup = 0x80000000, maximizeBox = 0x10000;
        var style = GetWindowLongPtr(handle, -16).ToInt64();
        if ((style & popup) == 0 || (style & maximizeBox) != 0 || !GetWindowRect(handle, out var bounds)) return false;
        var name = new System.Text.StringBuilder(128);
        GetClassName(handle, name, name.Capacity);
        var className = name.ToString();
        if (!className.StartsWith("Chrome_WidgetWin_", StringComparison.Ordinal) && className != "MozillaDialogClass") return false;
        var dpi = Math.Max(96, GetDpiForWindow(handle));
        return (bounds.Right - bounds.Left) * 96L <= 850 * dpi && (bounds.Bottom - bounds.Top) * 96L <= 680 * dpi;
    }

    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(nint hwnd);

    internal static bool DialogWindow(nint handle)
    {
        var name = new System.Text.StringBuilder(128);
        GetClassName(handle, name, name.Capacity);
        return name.ToString() == "#32770" || GetWindow(handle, 4) != 0;
    }

    internal static bool RecentInput(uint pid)
    {
        GetWindowThreadProcessId(GetForegroundWindow(), out var activePid);
        if (activePid != pid) return false;
        var state = new LastInput { Size = (uint)Marshal.SizeOf<LastInput>() };
        return GetLastInputInfo(ref state) && unchecked((uint)Environment.TickCount - state.Time) < 850;
    }
}
