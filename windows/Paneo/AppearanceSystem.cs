using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Runtime.InteropServices;
using Microsoft.Win32;
using Paneo.Core;

namespace Paneo;

internal sealed class AppearanceSystem : IAppearance
{
    const string Current = @"Software\Microsoft\Windows\CurrentVersion\";
    const string Advanced = Current + @"Explorer\Advanced";
    const string Theme = Current + @"Themes\Personalize";
    static readonly Dictionary<string, string> Keys = new Dictionary<string, string>
    {
        ["TaskbarAl"] = Advanced, ["TaskbarSmallIcons"] = Advanced,
        ["ShowTaskViewButton"] = Advanced, ["TaskbarDa"] = Advanced,
        ["SearchboxTaskbarMode"] = Current + "Search",
        ["AppsUseLightTheme"] = Theme, ["SystemUsesLightTheme"] = Theme,
        ["ColorPrevalence"] = Theme, ["EnableTransparency"] = Theme,
        ["AccentColor"] = @"Software\Microsoft\Windows\DWM",
        ["HideIcons"] = Advanced,
        ["IconSize"] = @"Software\Microsoft\Windows\Shell\Bags\1\Desktop",
        ["Hidden"] = Advanced, ["HideFileExt"] = Advanced, ["UseCompactMode"] = Advanced
    };

    [StructLayout(LayoutKind.Sequential)] struct Bar
    {
        public uint Size;
        public IntPtr Handle;
        public uint Message, Edge;
        public int Left, Top, Right, Bottom;
        public IntPtr Parameter;
    }
    [StructLayout(LayoutKind.Sequential)] struct Accent
    {
        public int State, Flags, Tint, Animation;
    }
    [StructLayout(LayoutKind.Sequential)] struct Attr
    {
        public int Attribute;
        public IntPtr Data;
        public UIntPtr Size;
    }
    [DllImport("shell32.dll")] static extern UIntPtr SHAppBarMessage(uint message, ref Bar data);
    [DllImport("shell32.dll")] static extern void SHChangeNotify(int change, uint flags, IntPtr a, IntPtr b);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string name, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr hwnd, uint message, IntPtr param, string area, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll")] static extern bool GetWindowCompositionAttribute(IntPtr h, ref Attr value);
    [DllImport("user32.dll")] static extern bool SetWindowCompositionAttribute(IntPtr h, ref Attr value);

    public static bool Eleven => Environment.OSVersion.Version.Build >= 22000;
    static IntPtr Tray()
    {
        var handle = FindWindow("Shell_TrayWnd", null);
        return handle != IntPtr.Zero ? handle : throw new InvalidOperationException("Explorer");
    }

    static string Composition(string value)
    {
        if (Eleven) throw new NotSupportedException("Windows 11");
        var tray = Tray();
        var data = new Attr { Attribute = 19, Size = (UIntPtr)16, Data = Marshal.AllocHGlobal(16) };
        try
        {
            if (value == null)
            {
                if (!GetWindowCompositionAttribute(tray, ref data)) throw new NotSupportedException("WCA_ACCENT_POLICY");
                var a = Marshal.PtrToStructure<Accent>(data.Data);
                return string.Join(":", tray.ToInt64(), a.State, a.Flags, a.Tint, a.Animation);
            }
            var parts = value.Split(':').Select(long.Parse).ToArray();
            if (parts.Length != 5 || parts[0] != tray.ToInt64()) throw new InvalidOperationException("Explorer");
            var attr = new Accent { State = (int)parts[1], Flags = (int)parts[2], Tint = (int)parts[3], Animation = (int)parts[4] };
            Marshal.StructureToPtr(attr, data.Data, false);
            if (!SetWindowCompositionAttribute(tray, ref data)) throw new NotSupportedException("WCA_ACCENT_POLICY");
            return value;
        }
        finally { Marshal.FreeHGlobal(data.Data); }
    }

    public static string Tint(string style) => Tray().ToInt64() + ":" + style;

    public string Read(string key)
    {
        if (key == "AutoHide")
        {
            var bar = new Bar { Size = (uint)Marshal.SizeOf<Bar>(), Handle = Tray() };
            return (SHAppBarMessage(4, ref bar).ToUInt64() & 1) == 1 ? "1" : "0";
        }
        if (key == "Tint") return Composition(null);
        using var root = Registry.CurrentUser.OpenSubKey(Keys[key]);
        var value = root?.GetValue(key);
        if (value == null) return null;
        if (!(value is int n)) throw new InvalidOperationException(key);
        return n.ToString(CultureInfo.InvariantCulture);
    }

    public void Write(string key, string value)
    {
        if (key == "AutoHide")
        {
            var bar = new Bar { Size = (uint)Marshal.SizeOf<Bar>(), Handle = Tray(), Parameter = value == "1" ? (IntPtr)1 : IntPtr.Zero };
            SHAppBarMessage(10, ref bar);
            return;
        }
        if (key == "Tint") { Composition(value ?? throw new InvalidOperationException(key)); return; }
        using var root = Registry.CurrentUser.CreateSubKey(Keys[key]);
        if (value == null) root.DeleteValue(key, false);
        else root.SetValue(key, int.Parse(value, CultureInfo.InvariantCulture), RegistryValueKind.DWord);
        if (Keys[key] == Advanced || key == "IconSize") SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);
        SendMessageTimeout((IntPtr)0xffff, 0x001A, IntPtr.Zero, Keys[key] == Theme ? "ImmersiveColorSet" : "TraySettings", 2, 100, out _);
    }
}
