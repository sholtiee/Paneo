using System;
using System.Linq;
using System.Runtime.InteropServices;
using Paneo.Core;
using Screen = System.Windows.Forms.Screen;

namespace Paneo;

internal sealed partial class Shell
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct DisplayDevice
    {
        public int Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Interface;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplayDevices(string adapterName, uint index, ref DisplayDevice result, uint flags);

    static MonitorInfo Identify(Screen screen)
    {
        const uint InterfaceName = 1; // EDD_GET_DEVICE_INTERFACE_NAME
        const uint Active = 1; // DISPLAY_DEVICE_ACTIVE (monitor, not adapter)
        string path = null, model = null;
        int connected = 0;
        for (uint index = 0; index < 64; ++index)
        {
            var device = new DisplayDevice { Size = Marshal.SizeOf<DisplayDevice>() };
            if (!EnumDisplayDevices(screen.DeviceName, index, ref device, InterfaceName)) break;
            if ((device.Flags & Active) == 0) continue;
            ++connected;
            model = device.Description?.Trim();
            // The fixed-size buffer may truncate long interface paths.
            path = device.Interface?.Length < 127 ? device.Interface : null;
        }
        string size = screen.Bounds.Width + " × " + screen.Bounds.Height;
        if (connected != 1) return new MonitorInfo(screen.DeviceName, null, size);
        string label = string.IsNullOrWhiteSpace(model) ? size : model + " · " + size;
        return new MonitorInfo(screen.DeviceName, path, label);
    }

    static DisplayTopology Connected() => new DisplayTopology(Screen.AllScreens.Select(Identify));

    string DisplayText(DisplayTopology topology, string id)
    {
        var screen = topology.Find(id);
        const string prefix = @"\\.\DISPLAY";
        string Number(string name) => name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)
            ? L("Display ", "Монитор ") + name.Substring(prefix.Length) : name;
        if (screen != null)
            return Number(screen.DeviceName) + " · " + screen.Label +
                (screen.ByNumber ? L(" · by number", " · по номеру") : "");
        var label = state.MonitorLabels.TryGetValue(id, out var saved) ? saved : Number(id);
        if (id.StartsWith("monitor:", StringComparison.OrdinalIgnoreCase))
        {
            if (label == id) label = L("Display", "Монитор");
            label += " · " + id.Substring(Math.Max(0, id.Length - 6));
        }
        return label + L(" (offline)", " (отключён)");
    }
}
