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
