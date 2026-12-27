using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using Paneo.Core;
using Forms = System.Windows.Forms;

namespace Paneo;

internal static class Windows
{
    internal sealed class Item
    {
        public IntPtr Handle;
        public int Pid;
        public string App, Title;
        public int Ordinal;
        public Box Bounds;
        public bool Maximized;
        public override string ToString() => App + "   ·   " + Title;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct Rect
    {
        public int Left, Top, Right, Bottom;
        public Box Box => new Box(Left, Top, Right - Left, Bottom - Top);
    }

    delegate bool Callback(IntPtr hwnd, IntPtr param);
    [DllImport("user32.dll")] static extern bool EnumWindows(Callback callback, IntPtr param);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr hwnd);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out int pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hwnd, StringBuilder s, int count);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hwnd, StringBuilder s, int count);
    [DllImport("user32.dll")] static extern IntPtr GetWindowLongPtrW(IntPtr hwnd, int index);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out Rect bounds);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd, int id, out Rect bounds, int size);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd, int id, out int value, int size);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd, int command);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr hwnd, int id, uint mods, uint key);
    [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr hwnd, int id);
    static readonly int Owner = Process.GetCurrentProcess().Id;

    public static Box Area(Forms.Screen display)
    {
        var r = display.WorkingArea;
        return new Box(r.X, r.Y, r.Width, r.Height);
    }

    public static List<Item> List()
    {
        var windows = new List<Item>();
        EnumWindows((h, _) =>
        {
            if (!IsWindowVisible(h) || IsIconic(h) || (GetWindowLongPtrW(h, -20).ToInt64() & 0x08000080L) != 0) return true;
            if (DwmGetWindowAttribute(h, 14, out int cloaked, 4) == 0 && cloaked != 0) return true;
            GetWindowThreadProcessId(h, out int pid);
            if (pid == Owner || pid <= 4) return true;
            var text = new StringBuilder(512);
            if (GetClassName(h, text, text.Capacity) == 0) return true;
            switch (text.ToString())
            {
                case "Progman":
                case "WorkerW":
                case "Shell_TrayWnd":
                case "Shell_SecondaryTrayWnd":
                case "Windows.UI.Core.CoreWindow":
                case "XamlExplorerHostIslandWindow":
                    return true;
            }
            text.Clear();
            if (GetWindowText(h, text, text.Capacity) == 0) return true;
            try
            {
                using var process = Process.GetProcessById(pid);
                string name = process.ProcessName;
                if (name == "Paneo.Renderer" || name == "ShellExperienceHost" || name == "StartMenuExperienceHost") return true;
                var item = Read(h, pid);
                if (item != null) { item.Title = text.ToString(); item.App = name; windows.Add(item); }
            }
            catch (Exception ex) when (ex is ArgumentException || ex is System.ComponentModel.Win32Exception || ex is InvalidOperationException) { }
            return true;
        }, IntPtr.Zero);
        foreach (var group in windows.GroupBy(w => w.App))
        {
            int i = 0;
            foreach (var window in group.OrderBy(w => w.Handle.ToInt64())) window.Ordinal = i++;
        }
        return windows;
    }

    public static Item Read(IntPtr h, int pid)
    {
        GetWindowThreadProcessId(h, out int actual);
        if (pid != actual || !GetWindowRect(h, out Rect r)) return null;
        if (DwmGetWindowAttribute(h, 9, out Rect visible, 16) == 0) r = visible;
        return r.Box.W <= 0 || r.Box.H <= 0 ? null : new Item { Handle = h, Pid = pid, Bounds = r.Box, Maximized = IsZoomed(h) };
    }

    public static bool Position(Item item, Box bounds)
    {
        var h = item.Handle;
        var current = Read(h, item.Pid);
        if (current == null || !GetWindowRect(h, out Rect raw)) return false;
        var b = current.Bounds;
        return SetWindowPos(h, IntPtr.Zero, bounds.X + raw.Left - b.X, bounds.Y + raw.Top - b.Y,
            bounds.W + raw.Box.W - b.W, bounds.H + raw.Box.H - b.H, 0x4014); // asynchronous, no focus/z-order change
    }

    public static bool Show(Item item, bool maximize) =>
        Read(item.Handle, item.Pid) != null && ShowWindowAsync(item.Handle, maximize ? 3 : 9);
}
