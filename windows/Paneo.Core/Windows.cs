using System;
using System.Collections.Generic;
using System.Linq;
using Newtonsoft.Json;

namespace Paneo.Core;

public struct Box
{
    public int X, Y, W, H;
    public Box(int x, int y, int w, int h) { X = x; Y = y; W = w; H = h; }
    public long Overlap(Box other) =>
        (long)Math.Max(0, Math.Min(X + W, other.X + other.W) - Math.Max(X, other.X)) *
        Math.Max(0, Math.Min(Y + H, other.Y + other.H) - Math.Max(Y, other.Y));

    public Box Fit(Box area)
    {
        int w = Math.Max(1, Math.Min(W, area.W)), h = Math.Max(1, Math.Min(H, area.H));
        return new Box(Math.Max(area.X, Math.Min(X, area.X + area.W - w)),
            Math.Max(area.Y, Math.Min(Y, area.Y + area.H - h)), w, h);
    }

    public Box Transfer(Box from, Box to)
    {
        int Map(int x, int a, int b, int c, int d) => c + (int)Math.Round((x - a) * (double)d / Math.Max(1, b));
        return new Box(Map(X, from.X, from.W, to.X, to.W), Map(Y, from.Y, from.H, to.Y, to.H),
            Map(W, 0, from.W, 0, to.W), Map(H, 0, from.H, 0, to.H)).Fit(to);
    }
}

public sealed class Command
{
    public readonly string Id, English, Russian;
    readonly int x1, y1, x2, y2;
    Command(string id, string en, string ru, int x1 = 0, int y1 = 0, int x2 = 6, int y2 = 6)
    {
        Id = id; English = en; Russian = ru;
        this.x1 = x1; this.y1 = y1; this.x2 = x2; this.y2 = y2;
    }
    public static readonly Command[] All =
    {
        new Command("left-half","Left half","Левая половина",0,0,3,6),
        new Command("right-half","Right half","Правая половина",3,0,6,6),
        new Command("top-half","Top half","Верхняя половина",0,0,6,3),
        new Command("bottom-half","Bottom half","Нижняя половина",0,3),
        new Command("top-left","Top left","Слева сверху",0,0,3,3),
        new Command("top-right","Top right","Справа сверху",3,0,6,3),
        new Command("bottom-left","Bottom left","Слева снизу",0,3,3,6),
        new Command("bottom-right","Bottom right","Справа снизу",3,3),
        new Command("first-third","First third","Первая треть",0,0,2,6),
        new Command("center-third","Center third","Средняя треть",2,0,4,6),
        new Command("last-third","Last third","Последняя треть",4,0),
        new Command("first-two-thirds","First two thirds","Первые две трети",0,0,4,6),
        new Command("last-two-thirds","Last two thirds","Последние две трети",2,0),
        new Command("center","Center","По центру"),
        new Command("previous-display","Previous display","Предыдущий монитор"),
        new Command("next-display","Next display","Следующий монитор"),
        new Command("maximize","Maximize","Развернуть"),
        new Command("restore","Restore","Восстановить"),
        new Command("undo","Undo","Отменить"),
        new Command("redo","Redo","Повторить"),
        new Command("recover","Recover windows","Вернуть окна на экран"),
        new Command("paneo-map","Open map","Открыть карту")
    };

    public Box Place(Box window, Box from, Box target)
    {
        if (Id == "center")
            return new Box(target.X + (target.W - window.W) / 2, target.Y + (target.H - window.H) / 2,
                window.W, window.H).Fit(target);
        if (Id == "next-display" || Id == "previous-display") return window.Transfer(from, target);
        if (Id == "restore") return window;
        return new Box(target.X + target.W * x1 / 6, target.Y + target.H * y1 / 6,
            target.W * x2 / 6 - target.W * x1 / 6, target.H * y2 / 6 - target.H * y1 / 6);
    }
}

public sealed class History<T>
{
    readonly List<T> past = new List<T>(), future = new List<T>();
    public void Add(T value) { future.Clear(); past.Add(value); if (past.Count > 40) past.RemoveAt(0); }
    public bool Replay(bool redo, Func<T, T> apply)
    {
        var source = redo ? future : past;
        if (source.Count == 0) return false;
        int last = source.Count - 1;
        var reversed = apply(source[last]);
        source.RemoveAt(last);
        (redo ? past : future).Add(reversed);
        return true;
    }
}

public sealed class LayoutItem
{
    public string App, Display;
    public int Ordinal;
    public Box Area, Bounds;
    public bool Maximized;
}

public sealed class Layout
{
    public string Id = Guid.NewGuid().ToString("N"), Name;
    public List<LayoutItem> Items = new List<LayoutItem>();
}

public sealed partial class Settings
{
    public List<Layout> Layouts = new List<Layout>();
    public List<string> Favorites = new List<string> { "left-half", "right-half", "maximize" };
    public Dictionary<string, string> Hotkeys = new Dictionary<string, string>
    {
        ["paneo-map"] = "Ctrl+Alt+Space", ["left-half"] = "Ctrl+Alt+Left", ["right-half"] = "Ctrl+Alt+Right"
    };
}
