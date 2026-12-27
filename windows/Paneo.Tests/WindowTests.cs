using System.Linq;
using Paneo.Core;

partial class Tests
{
    static partial void Windows()
    {
        var a = new Box(-1201, -60, 1201, 1919);
        var b = new Box(0, 40, 1920, 1040);
        var w = new Box(120, 75, 710, 391);
        Box At(string id) => Command.All.Single(c => c.Id == id).Place(w, b, a);
        var left = At("left-half");
        var right = At("right-half");
        Check(left.X == -1201 && left.X + left.W == right.X && right.X + right.W == 0, "Odd, offset split");
        Check(At("first-two-thirds").W + At("last-third").W == a.W, "No gap or overflow");
        Check(At("center").X == -956, "Center on negative monitor");
        Check(At("next-display").Overlap(a) == (long)At("next-display").W * At("next-display").H, "Transfer fully visible");
        var sizes = new[] { 960, 1200, 1536, 1920, 2160 };
        for (int cycle = 0; cycle < 20; cycle++)
        {
            var portrait = new Box(-1201, -178, 1201, 1919);
            var upper = new Box(-134, -1080, sizes[cycle % sizes.Length], 1037);
            var home = cycle % 2 == 0 ? portrait : upper;
            var quarter = At("bottom-left").Transfer(a, home);
            var primary = quarter.Transfer(home, b);
            var back = primary.Transfer(b, home);
            Check(primary.Overlap(b) == (long)primary.W * primary.H && back.Overlap(home) == (long)back.W * back.H,
                "Reconnect negative and upper display " + cycle);
            Check(System.Math.Abs(back.X - quarter.X) <= 1 && System.Math.Abs(back.Y - quarter.Y) <= 1 &&
                  System.Math.Abs(back.W - quarter.W) <= 1 && System.Math.Abs(back.H - quarter.H) <= 1, "Round-trip DPI");
        }
        var state = new Settings();
        Check(Command.All.Select(c => c.Id).Distinct().Count() == Command.All.Length &&
            Command.All.All(c => c.English.Length > 0 && c.Russian.Length > 0), "All Windows commands have two labels and a stable ID");
        Check(state.Hotkeys.Keys.All(key => Command.All.Any(c => c.Id == key)), "Every default shortcut resolves");
        var history = new History<int>();
        for (int i = 0; i < 1000; i++)
        {
            var cmd = Command.All[i % 17];
            var dest = i % 2 == 0 ? a : b;
            w = cmd.Place(w, i % 2 == 0 ? b : a, dest);
            Check(w.Overlap(dest) == (long)w.W * w.H && w.W > 0 && w.H > 0, cmd.Id + " fits target");
            history.Add(i);
        }
        for (int index = 999; index >= 960; index--)
            Check(history.Replay(false, old => { Check(old == index, "Undo order"); return old; }), "Undo limit");
        Check(!history.Replay(false, i => i), "Exactly forty moves");
        Check(history.Replay(true, i => i), "Redo exists");
        history.Add(99);
        Check(!history.Replay(true, i => i), "Branch clears redo");
    }
}
