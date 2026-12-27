using System;
using System.IO;
using System.Linq;
using Newtonsoft.Json.Linq;
using Paneo.Core;

partial class Tests
{
    static void Displays()
    {
        const string first = @"\\.\DISPLAY1", second = @"\\.\DISPLAY2";
        const string a = @"\\?\DISPLAY#VENDOR#A", b = @"\\?\DISPLAY#VENDOR#B";
        var desk = new DisplayTopology(new[] { new MonitorInfo(first, a, "Monitor A"), new MonitorInfo(second, b, "Monitor B") });
        var swapped = new DisplayTopology(new[] { new MonitorInfo(first, b.ToLowerInvariant()), new MonitorInfo(second, a) });
        var missing = new DisplayTopology(new[] { new MonitorInfo(second, a) });
        var state = new Settings();
        var movie = new Media { Type = "video", Path = @"C:\Demo.mp4" };
        state.Library.Add(movie);
        var group = new WallpaperGroup { Mode = "single", Playlist = { movie.Id }, Displays = { second } };
        state.Desktop.Groups.Add(group);
        var profile = state.Profiles[0];
        profile.Monitor = second;
        profile.Plan = Files.Copy(state.Desktop);
        state.LastGood = Files.Copy(state.Desktop);
        state.Previous = Files.Copy(state.Desktop);
        state.Layouts.Add(new Layout { Items = { new LayoutItem { Display = second } } });
        JArray Groups(DesktopPlan plan, DisplayTopology current) =>
            (JArray)JObject.Parse(Files.Json(plan.Config(state.Library, false, current)))["groups"];
        string Target(DesktopPlan plan, DisplayTopology current) => (string)Groups(plan, current).Single()["displays"].Single();

        Check(Target(state.Desktop, desk) == second, "Legacy Windows display names still work");
        desk.Bind(state);
        var anchor = desk.Anchor(second);
        Check(anchor != second && state.MonitorLabels[anchor] == "Monitor B", "Cache the friendly name, not the interface path");
        Check(!Files.Json(state).Contains("VENDOR"), "Hardware path is not serialized");
        Check(profile.Monitor == anchor && state.Layouts.Single().Items.Single().Display == anchor, "Migrate trigger and layout");
        Check(!swapped.SameAs(desk) && !swapped.JustConnected(profile.Monitor, desk), "Renumbering does not pretend a monitor connected");

        var persisted = Files.Copy(state);
        swapped.Bind(persisted);
        foreach (var plan in new[] { persisted.Desktop, persisted.LastGood, persisted.Previous, persisted.Profiles[0].Plan })
        {
            Check(Target(plan, swapped) == first, "Wallpaper resolves to current Windows device name");
            Check(!Groups(plan, missing).Any(), "Another monitor cannot steal the disconnected display's wallpaper");
        }
        Check(swapped.Find(persisted.Layouts.Single().Items.Single().Display).DeviceName == first, "Layout follows physical monitor B");
        Check(swapped.JustConnected(profile.Monitor, missing), "B's profile triggers on reconnect");
        Check(!missing.JustConnected(profile.Monitor, desk), "No trigger when B disappears");
        Check(missing.Choices(new[] { anchor }).Length == 2, "Show offline choice separately");
        Check(swapped.Choices(new[] { anchor, first }).Length == 2, "No duplicate stable and legacy entries");

        var ambiguous = new DisplayTopology(new[] { new MonitorInfo(first, a), new MonitorInfo(second, a.ToLowerInvariant()) });
        Check(ambiguous.Items.All(m => m.ByNumber) && ambiguous.Find(desk.Anchor(first)) == null, "Duplicate interfaces have no arbitrary winner");
        Check(new DisplayTopology(new[] { new MonitorInfo(first) }).Anchor(first) == first, "No interface uses the slot");
        var wildcard = new DesktopPlan { Groups = { new WallpaperGroup { Playlist = { movie.Id } } } };
        Check(!Groups(wildcard, swapped).Single()["displays"].Any(), "Empty selection remains all displays");
        persisted.Desktop.Groups.Add(new WallpaperGroup { Playlist = { movie.Id }, Displays = { first } });
        Reject(() => Groups(persisted.Desktop, swapped), "Overlap checks compare resolved monitors, not saved aliases");
    }
}
