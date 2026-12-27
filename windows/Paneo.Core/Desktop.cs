using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace Paneo.Core;

public sealed class Effects
{
    public Dictionary<string, JToken> Parameters = new Dictionary<string, JToken>();
    public string Fit = "cover";
    public double Volume, Speed = 1, Start, End, Brightness = 1, Contrast = 1, Saturation = 1, Blur, AnchorX = .5, AnchorY = .5;
    public int Fps = 30;
    public bool AutoFps;
    public double ResolutionScale = 1;
    public bool Loop = true, Cursor, PauseOnBattery, PauseFullscreen = true, Duck;
}

public sealed class Media
{
    public string Id = Guid.NewGuid().ToString("N"), Type, Path, Name;
    public bool Favorite, Example;
    public Manifest Scene;
    public Effects Settings = new Effects();

    public string Title(bool ru) => ru && !string.IsNullOrEmpty(Scene?.NameRu) ? Scene.NameRu : Name;

    public static Media FromScene(string path, Manifest manifest)
    {
        var item = new Media { Type = "scene", Path = path, Name = manifest.Name, Scene = manifest };
        foreach (var p in manifest.Parameters) item.Settings.Parameters.Add(p.Id, p.Default.DeepClone());
        return item;
    }
}

public sealed class WallpaperGroup
{
    public string Mode = "duplicate";
    public List<string> Displays = new List<string>();
    public List<string> Playlist = new List<string>();
    public int Index, Interval = 300;
    public double Fade = .4;
    public bool Shuffle;
    [JsonIgnore] public string Selected => Playlist.Count > 0 ? Playlist[Math.Max(0, Math.Min(Index, Playlist.Count - 1))] : null;
    public void Next(Random random)
    {
        Index = Playlist.Count <= 1 ? 0 : (Index + (Shuffle ? random.Next(1, Playlist.Count) : 1)) % Playlist.Count;
    }
}

public sealed class DesktopPlan
{
    public List<WallpaperGroup> Groups = new List<WallpaperGroup>();
    public Dictionary<string, Effects> Styles = new Dictionary<string, Effects>();

    public object Config(IReadOnlyList<Media> library, bool paused, DisplayTopology connected, bool preview = false)
    {
        var groups = new List<object>();
        var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var group in Groups)
        {
            var item = library.FirstOrDefault(x => x.Id == group.Selected);
            if (item == null) throw new InvalidDataException("Playlist");
            var target = group.Displays.Count == 0
                ? connected.Items.Select(m => m.DeviceName).ToList()
                : group.Displays.Select(id => connected.Find(id)?.DeviceName).Where(name => name != null)
                    .Distinct(StringComparer.OrdinalIgnoreCase).ToList();
            if (!preview && target.Count == 0) continue;
            if (!preview && (target.Any(id => !used.Add(id)) || (group.Mode == "single" && target.Count != 1)))
                throw new InvalidDataException("Display");
            var e = Styles.TryGetValue(item.Id, out var saved) ? saved : item.Settings;
            if (e.Start < 0 || (e.End != 0 && e.End <= e.Start)) throw new InvalidDataException("Start / End");
            groups.Add(new {
                item.Type, item.Path, e.Parameters, mode = preview ? "duplicate" : group.Mode,
                displays = preview || group.Displays.Count == 0 ? Array.Empty<string>() : target.ToArray(),
                e.Fit, e.AnchorX, e.AnchorY, volume = preview ? 0 : e.Volume, e.Speed, e.Loop, e.Start, e.End,
                e.Fps, e.AutoFps, e.ResolutionScale, e.Brightness, e.Contrast, e.Saturation, e.Blur, e.Cursor, e.PauseOnBattery, e.PauseFullscreen, e.Duck, group.Fade
            });
        }
        return new { paused, groups };
    }

    public DesktopPlan Freeze(List<Media> library)
    {
        var copy = Files.Copy(this);
        copy.Styles = library.Where(x => Groups.Any(g => g.Playlist.Contains(x.Id))).ToDictionary(x => x.Id, x => Files.Copy(x.Settings));
        return copy;
    }
}

// The media engine may report the first 'playing' state before an asynchronous
// decoder fault arrives. Keep the prior distinct plan until the next real switch.
public sealed class PlaybackRecovery
{
    readonly Settings state;
    bool fallingBack;
    public PlaybackRecovery(Settings settings) => state = settings;
    public void Begin() => fallingBack = false;

    public void Accept(DesktopPlan plan)
    {
        if (plan == null || Files.Json(plan) == Files.Json(state.LastGood)) return;
        state.Previous = fallingBack ? null : state.LastGood;
        state.LastGood = Files.Copy(plan);
    }

    public DesktopPlan Recover(DesktopPlan failed)
    {
        if (fallingBack) return null;
        fallingBack = true;
        var fallback = Files.Json(failed) == Files.Json(state.LastGood) ? state.Previous : state.LastGood;
        if (fallback == null) return null;
        state.LastGood = Files.Copy(fallback);
        state.Previous = null;
        return Files.Copy(fallback);
    }
}

public sealed class Profile
{
    public string Id = Guid.NewGuid().ToString("N"), Name, NameRu, Schedule, Monitor, Layout;
    public DesktopPlan Plan;
    public Dictionary<string, string> Appearance = new Dictionary<string, string>();
    public bool Pause;
    public bool MatchesTime(DateTime now) => !string.IsNullOrEmpty(Schedule) &&
        Schedule == now.ToString("HH:mm", System.Globalization.CultureInfo.InvariantCulture);
}

public sealed partial class Settings
{
    public bool ExamplesInstalled, Paused;
    public List<Media> Library = new List<Media>();
    public DesktopPlan Desktop = new DesktopPlan(), LastGood, Previous;
    public List<Profile> Profiles = new List<Profile>
    {
        new Profile { Name = "Work", NameRu = "Работа" }, new Profile { Name = "Relax", NameRu = "Отдых" },
        new Profile { Name = "Games", NameRu = "Игры", Pause = true },
        new Profile { Name = "Energy saver", NameRu = "Экономия энергии", Pause = true }
    };
}
