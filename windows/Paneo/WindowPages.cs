using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Paneo.Core;
using Screen = System.Windows.Forms.Screen;

namespace Paneo;

internal sealed partial class Shell
{
    void MapPage()
    {
        var windows = Windows.List();
        var displays = Screen.AllScreens;
        var topology = Connected();
        var canvas = new Canvas { Width = 680, Height = 190, ClipToBounds = true };
        var view = new Viewbox { Child = canvas, MaxHeight = 230, Margin = new Thickness(0, 10, 0, 0) };
        var search = Entry("", 235);
        var commands = new ListBox { Height = 184, BorderThickness = new Thickness(0), FontSize = 15 };
        var active = windows.FirstOrDefault();
        Screen picked = null;
        Button favorite = null;
        favorite = Btn("", () =>
        {
            if (!(commands.SelectedItem is ListBoxItem row)) return;
            var cmd = (Command)row.Tag;
            if (!state.Favorites.Remove(cmd.Id)) state.Favorites.Add(cmd.Id);
            Save();
            Filter(cmd);
        });
        var displayChoice = Choice(new[] { L("Current monitor", "Текущий монитор") }.Concat(displays.Select(d => DisplayText(topology, d.DeviceName))), 0,
            i => { picked = i == 0 ? null : displays[i - 1]; Preview(); }, 305);
        var windowChoice = Choice(windows.Select(w => w.ToString()), 0, i => { active = windows[i]; Preview(); }, 330);

        Named(windowChoice, L("Window", "Окно"));
        Named(displayChoice, L("Monitor", "Монитор"));
        Named(commands, L("Commands", "Команды"));

        void Preview()
        {
            var cmd = (commands.SelectedItem as ListBoxItem)?.Tag as Command;
            favorite.Content = cmd != null && state.Favorites.Contains(cmd.Id) ? L("★ Remove", "★ Убрать") : L("☆ Favorite", "☆ В избранное");
            canvas.Children.Clear();
            int left = displays.Min(d => d.Bounds.Left), top = displays.Min(d => d.Bounds.Top);
            double scale = Math.Min(660d / (displays.Max(d => d.Bounds.Right) - left), 176d / (displays.Max(d => d.Bounds.Bottom) - top));
            void Shape(Box area, string fill, string stroke, string text)
            {
                var caption = Label(text, 11);
                if (fill == "Accent") caption.SetResourceReference(TextBlock.ForegroundProperty, "OnAccent");
                var block = PanelBorder(caption, fill, stroke);
                block.BorderThickness = new Thickness(1.5);
                block.Width = Math.Max(1, area.W * scale - 2);
                block.Height = Math.Max(1, area.H * scale - 2);
                block.ClipToBounds = true;
                block.CornerRadius = new CornerRadius(4);
                Canvas.SetLeft(block, (area.X - left) * scale + 9);
                Canvas.SetTop(block, (area.Y - top) * scale + 6);
                canvas.Children.Add(block);
            }
            foreach (var display in displays) Shape(Windows.Area(display), "Map", "Outline", DisplayText(topology, display.DeviceName));
            if (active == null || cmd == null) return;
            active.Bounds = Windows.Read(active.Handle, active.Pid)?.Bounds ?? active.Bounds;
            Shape(active.Bounds, "Card", "Ink", "");
            if (cmd.Id == "undo" || cmd.Id == "redo" || cmd.Id == "recover" || cmd.Id == "paneo-map") return;
            Shape(Plan(cmd, active, picked).Bounds, "Accent", "OnAccent", active.App);
        }

        void Filter(Command selected)
        {
            commands.Items.Clear();
            foreach (var cmd in Command.All.OrderByDescending(c => state.Favorites.Contains(c.Id)))
            {
                if ((cmd.English + " " + cmd.Russian + " " + cmd.Id).IndexOf(search.Text.Trim(), StringComparison.OrdinalIgnoreCase) < 0) continue;
                var row = new ListBoxItem { Tag = cmd, Content = (state.Favorites.Contains(cmd.Id) ? "★  " : "     ") + L(cmd.English, cmd.Russian) +
                    (state.Hotkeys.TryGetValue(cmd.Id, out var gesture) ? "    ·    " + gesture : ""), Padding = new Thickness(8, 6, 8, 6) };
                commands.Items.Add(row);
                if (cmd == selected) commands.SelectedItem = row;
            }
            if (commands.SelectedIndex < 0 && commands.Items.Count > 0) commands.SelectedIndex = 0;
            Preview();
        }
        void Apply()
        {
            if (commands.SelectedItem is ListBoxItem row) Execute((Command)row.Tag, active, picked);
        }
        commands.SelectionChanged += (_, __) => Preview();
        commands.MouseDoubleClick += (_, __) => Apply();
        commands.PreviewKeyDown += (_, e) => { if (e.Key == Key.Enter) { Apply(); e.Handled = true; } };
        search.TextChanged += (_, __) => Filter(null);
        search.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter) Apply();
            else if (e.Key == Key.Down && commands.SelectedIndex + 1 < commands.Items.Count) commands.SelectedIndex++;
            else if (e.Key == Key.Up && commands.SelectedIndex > 0) commands.SelectedIndex--;
            else return;
            e.Handled = true;
            if (commands.SelectedItem != null) commands.ScrollIntoView(commands.SelectedItem);
        };
        Add(Card(Wrap(windowChoice, displayChoice, Named(Btn("↻", () => Navigate(current)), L("Refresh", "Обновить"))),
            windows.Count == 0 ? Label(L("Open a window, then refresh.", "Откройте окно и обновите список.")) : null, view),
            Card(Wrap(Label(L("Search", "Найти")), search, favorite, Btn(L("Apply", "Применить"), Apply, true)), commands));
        Filter(null);
        search.Loaded += (_, __) => search.Focus();
    }

    void ShortcutPage()
    {
        Add(Label(L("Use a modifier and a key, e.g. Ctrl+Alt+Left. Clear a field and save to remove the binding.",
            "Укажите модификатор и клавишу, например Ctrl+Alt+Left. Для удаления сохраните пустое поле.")));
        var entries = Command.All.Select(c => (id: c.Id, name: L(c.English, c.Russian))).ToList();
        ProfileShortcuts(entries);
        var rows = Col();
        foreach (var entry in entries)
        {
            var label = Label(entry.name); label.Width = 210;
            var field = Entry(state.Hotkeys.TryGetValue(entry.id, out var key) ? key : "");
            rows.Children.Add(Wrap(label, field, Btn(L("Save", "Сохранить"), () =>
            {
                var candidate = field.Text.Trim();
                if (candidate == "") state.Hotkeys.Remove(entry.id);
                else state.Hotkeys[entry.id] = candidate;
                var error = Register(entry.id);
                if (error != "")
                {
                    if (key == null) state.Hotkeys.Remove(entry.id);
                    else state.Hotkeys[entry.id] = key;
                    Register();
                    Notify(error);
                    return;
                }
                key = candidate == "" ? null : candidate;
                Save(); Notify(L("Saved", "Сохранено"));
            })));
        }
        Add(Card(rows));
    }

    void LayoutPage()
    {
        var field = Named(Entry(L("My layout", "Моя раскладка"), 230), L("Layout name", "Имя раскладки"));
        Add(Card(Label(L("Save positions of visible windows. Matches use app names and window order, without storing titles.",
            "Сохраните позиции видимых окон. Сопоставление по приложению и порядку окон, без записи заголовков.")),
            Wrap(field, Btn(L("Capture", "Сделать снимок"), () =>
            {
                var layout = new Layout { Name = field.Text.Trim() };
                if (layout.Name == "") return;
                var topology = Connected();
                foreach (var w in Windows.List())
                    layout.Items.Add(new LayoutItem { App = w.App, Ordinal = w.Ordinal, Bounds = w.Bounds, Maximized = w.Maximized,
                        Area = Windows.Area(Source(w)), Display = topology.Anchor(Source(w).DeviceName) });
                state.Layouts.Add(layout); Save(); Navigate(current);
            }, true))));
        foreach (var layout in state.Layouts)
            Add(Card(Label(layout.Name + "   ·   " + layout.Items.Count, 16, true),
                Wrap(Btn(L("Apply", "Применить"), () => ApplyLayout(layout)),
                    Btn(L("Delete", "Удалить"), () => { state.Layouts.Remove(layout); Save(); Navigate(current); }))));
    }
}
