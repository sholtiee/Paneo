using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using Paneo.Core;
using Screen = System.Windows.Forms.Screen;
using Item = Paneo.Windows.Item;

namespace Paneo;

internal sealed partial class Shell
{
    readonly History<List<Item>> history = new History<List<Item>>();
    readonly Dictionary<IntPtr, Item> original = new Dictionary<IntPtr, Item>();
    readonly Dictionary<int, string> shortcuts = new Dictionary<int, string>();
    IntPtr messageWindow;
    int mapIndex;
    bool arranging;

    partial void LoadWindows()
    {
        messageWindow = new WindowInteropHelper(this).Handle;
        HwndSource.FromHwnd(messageWindow).AddHook(OnMessage);
        Register();
    }
    partial void WindowPages()
    {
        mapIndex = pages.Count;
        pages.Add((L("Window map", "Карта окон"), "\uE7F4", MapPage));
        pages.Add((L("Layouts", "Раскладки"), "\uE8A9", LayoutPage));
        pages.Add((L("Hotkeys", "Сочетания"), "\uE765", ShortcutPage));
    }
    partial void StopWindows()
    {
        foreach (var key in shortcuts.Keys) Windows.UnregisterHotKey(messageWindow, key);
        shortcuts.Clear();
    }

    string Register(string required = null)
    {
        StopWindows();
        var failed = new Dictionary<string, string>();
        var attempts = new HashSet<(uint modifiers, uint key)>();
        int id = 100;
        foreach (var entry in state.Hotkeys.OrderBy(e => e.Key == required))
        {
            try
            {
                var gesture = (KeyGesture)new KeyGestureConverter().ConvertFromInvariantString(entry.Value);
                uint mods = (uint)gesture.Modifiers, key = (uint)KeyInterop.VirtualKeyFromKey(gesture.Key);
                if (mods != 0 && key != 0 && attempts.Add((mods, key)) &&
                    Windows.RegisterHotKey(messageWindow, ++id, mods | 0x4000, key))
                {
                    shortcuts[id] = entry.Key;
                    continue;
                }
            }
            catch (Exception ex) when (ex is NotSupportedException || ex is ArgumentException || ex is FormatException) { }
            failed.Add(entry.Key, entry.Value);
        }
        var result = failed.Count == 0 ? "" : L("Unavailable: ", "Недоступны: ") + string.Join(", ", failed.Values);
        Notify(result);
        return required == null || failed.ContainsKey(required) ? result : "";
    }

    IntPtr OnMessage(IntPtr hwnd, int message, IntPtr wparam, IntPtr lparam, ref bool handled)
    {
        if (message == 0x007e || (message == 0x0219 && wparam.ToInt64() == 7)) DisplayChanged();
        if (message == 0x0312 && shortcuts.TryGetValue(wparam.ToInt32(), out var id))
        {
            handled = true;
            Dispatcher.BeginInvoke(new Action(() =>
            {
                if (id.StartsWith("profile:", StringComparison.Ordinal)) { LaunchProfile(id.Substring(8)); return; }
                var cmd = Command.All.FirstOrDefault(c => c.Id == id);
                if (cmd == null) return;
                var active = Windows.GetForegroundWindow();
                Execute(cmd, Windows.List().FirstOrDefault(w => w.Handle == active), null);
            }));
        }
        return IntPtr.Zero;
    }
    partial void DisplayChanged();
    partial void LaunchProfile(string id);
    partial void ProfileShortcuts(List<(string id, string name)> entries);

    static Screen Source(Item w) => Screen.FromHandle(w.Handle);
    static Screen Destination(string id, Item item, Screen chosen)
    {
        var screens = Screen.AllScreens;
        int i = Array.FindIndex(screens, s => s.DeviceName == Source(item).DeviceName);
        if (id == "previous-display") return screens[(i + screens.Length - 1) % screens.Length];
        if (id == "next-display") return screens[(i + 1) % screens.Length];
        return chosen ?? Source(item);
    }
    static Item Target(Item item, Box bounds, bool maximize = false) =>
        new Item { Handle = item.Handle, Pid = item.Pid, Bounds = bounds, Maximized = maximize };

    static Item Reachable(Item saved)
    {
        if (Screen.AllScreens.Any(s => Windows.Area(s).Overlap(saved.Bounds) > 0)) return saved;
        return Target(saved, saved.Bounds.Fit(Windows.Area(Source(saved))), saved.Maximized);
    }

    Item Plan(Command cmd, Item w, Screen screen)
    {
        if (cmd.Id == "restore" && original.TryGetValue(w.Handle, out var saved) && saved.Pid == w.Pid)
            return Reachable(saved);
        var area = Windows.Area(Destination(cmd.Id, w, screen));
        return Target(w, cmd.Place(w.Bounds, Windows.Area(Source(w)), area), cmd.Id == "maximize");
    }

    void Execute(Command cmd, Item item, Screen screen)
    {
        if (arranging) return;
        switch (cmd.Id)
        {
            case "paneo-map": Navigate(mapIndex); Reveal(); return;
            case "undo":
            case "redo":
                if (!history.Replay(cmd.Id == "redo", targets =>
                {
                    var before = Snapshot(targets);
                    Move(targets.Select(Reachable).ToList(), false);
                    return before;
                })) Notify(L("History is empty", "История пуста"));
                return;
            case "recover":
                var areas = Screen.AllScreens.Select(Windows.Area).ToArray();
                var lost = Windows.List().Where(w => !areas.Any(a =>
                    a.Overlap(new Box(w.Bounds.X, w.Bounds.Y, w.Bounds.W, Math.Min(w.Bounds.H, 32))) >= 32 * 16));
                Move(lost.Select(w => Target(w, w.Bounds.Fit(Windows.Area(Source(w))))).ToList());
                return;
        }
        if (item == null) { Notify(L("Select a window", "Выберите окно")); return; }
        var currentItem = Windows.Read(item.Handle, item.Pid);
        if (currentItem == null) { Notify(L("Window closed", "Окно закрыто")); return; }
        if (cmd.Id == "restore" && (!original.TryGetValue(item.Handle, out var saved) || saved.Pid != item.Pid))
        {
            Windows.Show(item, false);
            return;
        }
        var target = Plan(cmd, currentItem, screen);
        Move(new List<Item> { target }, true, cmd.Id != "restore");
    }

    static List<Item> Snapshot(IEnumerable<Item> targets) => targets.Select(t => Windows.Read(t.Handle, t.Pid)).Where(w => w != null).ToList();

    async void Move(List<Item> targets, bool record = true, bool remember = true)
    {
        if (arranging) return;
        if (targets.Count == 0) { Notify(L("No matching windows", "Нет подходящих окон")); return; }
        arranging = true;
        try
        {
            var before = Snapshot(targets);
            foreach (var item in before.Where(i => i.Maximized)) Windows.Show(item, false);
            if (before.Any(i => i.Maximized)) await Task.Delay(130);
            var sent = targets.Where(t => Windows.Position(t, t.Bounds)).ToList();
            await Task.Delay(130);
            foreach (var t in sent.Where(t => t.Maximized)) Windows.Show(t, true);
            if (sent.Any(t => t.Maximized)) await Task.Delay(180);
            var after = Snapshot(sent);
            var moved = before.Where(b => after.Any(a => a.Handle == b.Handle &&
                (a.Maximized != b.Maximized || !a.Bounds.Equals(b.Bounds)))).ToList();
            if (!remember) foreach (var b in moved) original.Remove(b.Handle);
            if (record && moved.Count > 0) history.Add(moved);
            if (remember)
                foreach (var b in moved)
                    if (!original.TryGetValue(b.Handle, out var prior) || prior.Pid != b.Pid) original[b.Handle] = b;
            int accurate = sent.Count(t => after.Any(a => t.Handle == a.Handle && t.Maximized == a.Maximized &&
                (t.Maximized ? Windows.Area(Source(a)).Overlap(t.Bounds) > 0 :
                Math.Abs(a.Bounds.X - t.Bounds.X) <= 2 && Math.Abs(a.Bounds.Y - t.Bounds.Y) <= 2 &&
                Math.Abs(a.Bounds.W - t.Bounds.W) <= 2 && Math.Abs(a.Bounds.H - t.Bounds.H) <= 2)));
            Notify(L("Placed: ", "Размещено: ") + accurate + " / " + targets.Count +
                (accurate < targets.Count ? L(" · Size or access restricted", " · Ограничение размера или доступа") : ""));
        }
        finally { arranging = false; }
    }

    void ApplyLayout(Layout layout)
    {
        var windows = Windows.List();
        var topology = Connected();
        var targets = new List<Item>();
        foreach (var entry in layout.Items)
        {
            var w = windows.FirstOrDefault(x => x.App == entry.App && x.Ordinal == entry.Ordinal);
            if (w == null) continue;
            var name = topology.Find(entry.Display)?.DeviceName;
            var display = Screen.AllScreens.FirstOrDefault(s => s.DeviceName == name) ?? Source(w);
            targets.Add(Target(w, entry.Bounds.Transfer(entry.Area, Windows.Area(display)), entry.Maximized));
        }
        Move(targets);
    }
}
