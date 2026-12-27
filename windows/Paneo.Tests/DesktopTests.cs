using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using Paneo.Core;

partial class Tests
{
    const string ManifestJson = """
      {"schemaVersion":1,"id":"io.paneo.demo","name":"Stars","nameRu":"Звёзды","entry":"scene.js","preview":"preview.png",
      "parameters":[
          {"id":"StarCount","label":"Stars","type":"number","min":1,"max":10,"step":1,"default":7},
          {"id":"light","label":"Light","type":"boolean","default":true},
          {"id":"color","label":"Color","type":"color","default":"#327BC9"}]}
      """;

    static void Reject(Action action, string why)
    {
        try { action(); }
        catch (Exception ex) when (ex is InvalidDataException || ex is JsonException) { Check(true, why); return; }
        throw new Exception("Was not rejected: " + why);
    }

    static partial void Wallpapers(string temp)
    {
        var dir = Directory.CreateDirectory(Path.Combine(temp, "Scene")).FullName;
        File.WriteAllText(Path.Combine(dir, "scene.js"), "function frame() {}");
        File.WriteAllText(Path.Combine(dir, "manifest.json"), ManifestJson);
        File.WriteAllBytes(Path.Combine(dir, "preview.png"), Convert.FromBase64String(
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="));
        var scene = ScenePackage.Open(dir);
        var installed = scene.Install(Path.Combine(temp, "Мои обои"));
        Check(File.Exists(installed), "Package installed in internal library");
        var archive = Path.Combine(temp, "Pack.paneowallpaper");
        ZipFile.CreateFromDirectory(dir, archive);
        Check(ScenePackage.Open(archive).Manifest.NameRu == "Звёзды", "ZIP UTF-8 round trip");
        void InvalidArchive(string name, bool link = false)
        {
            string file = Path.Combine(temp, Guid.NewGuid() + ".zip");
            using (var z = ZipFile.Open(file, ZipArchiveMode.Create))
            {
                foreach (var f in Directory.GetFiles(dir))
                {
                    var e = z.CreateEntryFromFile(f, Path.GetFileName(f) == "scene.js" ? name : Path.GetFileName(f));
                    if (link) e.ExternalAttributes = unchecked((int)0xA1FF0000);
                }
            }
            Reject(() => ScenePackage.Open(file), "Unsafe entry: " + name);
        }
        InvalidArchive("../scene.js");
        InvalidArchive("manifest.json");
        InvalidArchive("scene.js", true);
        File.WriteAllText(Path.Combine(dir, "scene.js"), new string('a', 512 * 1024 + 1));
        Reject(() => ScenePackage.Open(dir), "Expanded size enforced");
        Reject(() => Manifest.Read(ManifestJson.Replace("StarCount", "constructor")), "Reserved name");
        Reject(() => Manifest.Read(ManifestJson.Replace("StarCount", "light")), "Duplicate parameter");
        Reject(() => Manifest.Read(ManifestJson.Replace("#327BC9", "invalid")), "Invalid RGB");
        Reject(() => Manifest.Read(ManifestJson.Replace("\"default\":7", "\"default\":21")), "Out of range");
        Reject(() => Manifest.Read(ManifestJson.Replace("scene.js", "../scene.js")), "Entry traversal");

        var media = Media.FromScene(installed, scene.Manifest);
        var initialSource = File.ReadAllText(media.Path);
        using (var draft = new SceneDraft(temp, media))
        {
            var preview = draft.Stage();
            Check(preview.Path != media.Path && draft.Confirmed() == null, "Edits are isolated until a frame is presented");
            File.WriteAllText(draft.Entry, "function frame(){background('#000000');}");
            Check(draft.Stamp != draft.LastSeen && File.ReadAllText(preview.Path) == initialSource,
                "External saves do not race the staged renderer input");
            draft.Presented();
            Check(draft.Confirmed() == null && File.ReadAllText(media.Path) == initialSource,
                "Acknowledging a prior version never publishes a newer edit");
            draft.Stage();
            draft.Presented();
            Check(draft.Confirmed() != null, "Only the displayed version can be imported");
            draft.Stage(); draft.Presented();
            File.WriteAllText(draft.Entry, "broken");
            draft.Stage();
            Check(!draft.Restore(() => false) && File.ReadAllText(draft.Entry) == "broken", "Declining recovery preserves edits");
        }
        using (var draft = new SceneDraft(temp, media))
        {
            Check(draft.Restore(() => true) && File.ReadAllText(draft.Entry).Contains("#000000"), "Recover prior working edit after restart");
            Check(draft.Restore(() => true) && File.ReadAllText(draft.Entry) == initialSource,
                "Replaying an identical edit does not displace previous source");
            Check(Directory.EnumerateDirectories(Path.Combine(temp, "Edits"), "*.backup-*").Count() == 2,
                "Restore preserves both displaced drafts");
            Check(File.ReadAllText(media.Path) == initialSource, "Draft recovery never modifies the desktop source");
        }
        var template = Path.Combine("Scenes", "Template");
        if (Directory.Exists(template)) Check(ScenePackage.Open(template).Manifest.Entry == "scene.js", "Editable packaged template");
        var video = new Media { Path = @"C:\Demo.mp4", Type = "video" };
        var settings = new Settings();
        settings.Library.Add(media); settings.Library.Add(video);
        var group = new WallpaperGroup { Mode = "panorama", Playlist = { media.Id, video.Id }, Displays = { "A", "B" } };
        settings.Desktop.Groups.Add(group);
        var plan = settings.Desktop.Freeze(settings.Library);
        var screens = new DisplayTopology(new[] { new MonitorInfo("A"), new MonitorInfo("B") });
        JObject Config(bool preview = false) => JObject.Parse(Files.Json(plan.Config(settings.Library, false, screens, preview)));
        var actual = Config()["groups"][0];
        Check((string)actual["mode"] == "panorama" && actual["displays"].Count() == 2, "Single group across two displays");
        Check((int)actual["parameters"]["StarCount"] == 7 && (bool)actual["parameters"]["light"], "Typed settings and case");
        plan.Styles[media.Id].Speed = 4;
        plan.Styles[media.Id].Cursor = true;
        var accelerated = Config(true)["groups"][0];
        Check((double)accelerated["speed"] == 4 && (bool)accelerated["cursor"], "Preview accepts a fourfold scene clock and pointer");
        Check((int)actual["fps"] == 30 && (double)actual["volume"] == 0 && (double)actual["anchorX"] == .5, "Safe initial settings");
        media.Settings.Parameters["StarCount"] = 2;
        Check((int)Config()["groups"][0]["parameters"]["StarCount"] == 7, "Saved profile settings are independent");
        var other = new WallpaperGroup { Mode = "single", Playlist = { video.Id }, Displays = { "A" } };
        plan.Groups.Add(other);
        Reject(() => Config(), "Reject intersecting display groups");
        plan.Groups.Remove(other);
        var offline = JObject.Parse(Files.Json(plan.Config(settings.Library, false, new DisplayTopology(new[] { new MonitorInfo("C") }))));
        Check(!offline["groups"].Any(), "Disconnected group does not bleed to primary");
        var stored = Files.Copy(settings);
        Check((int)stored.Library[0].Settings.Parameters["StarCount"] == 2, "Stored scene settings round trip");
        var playlist = plan.Groups[0];
        var random = new Random(42);
        playlist.Next(random);
        Check(playlist.Selected == video.Id, "Playlist order");
        plan.Styles[video.Id].Volume = .65;
        Check((double)Config(true)["groups"][0]["volume"] == 0, "Preview stays muted");
        Check((double)Config()["groups"][0]["volume"] == .65, "Explicit volume applied");
        plan.Styles[video.Id].AutoFps = true;
        plan.Styles[video.Id].ResolutionScale = .75;
        var quality = Config()["groups"][0];
        Check((bool)quality["autoFps"] && (double)quality["resolutionScale"] == .75, "Renderer quality settings");
        plan.Styles[video.Id].Start = 5; plan.Styles[video.Id].End = 4;
        Reject(() => Config(), "Invalid time interval");
        playlist.Shuffle = true;
        for (int i = 0; i < 50; i++)
        {
            string previous = playlist.Selected;
            playlist.Next(random);
            Check(previous != playlist.Selected, "Shuffle avoids immediate repeat");
        }
        var recovery = new PlaybackRecovery(settings);
        recovery.Begin();
        var initial = settings.Desktop.Freeze(settings.Library);
        recovery.Accept(initial);
        recovery.Begin();
        recovery.Accept(plan);
        recovery.Accept(plan);
        Check(recovery.Recover(plan).Groups[0].Selected == media.Id, "Decoder failure after playing restores prior plan");
        Check(recovery.Recover(initial) == null, "A failed fallback never loops");
        recovery.Begin();
        Check(recovery.Recover(plan).Groups[0].Selected == media.Id, "Immediate failure leaves active plan intact");
        var profile = new Profile { Schedule = "17:32" };
        Check(profile.MatchesTime(new DateTime(2026, 12, 27, 17, 32, 45)) && !profile.MatchesTime(new DateTime(2026, 12, 27, 17, 33, 00)), "Daily schedule");
        var examples = Path.Combine("Scenes", "Examples");
        if (!Directory.Exists(examples)) examples = Path.Combine(".build", examples);
        if (Directory.Exists(examples))
            foreach (var folder in Directory.GetDirectories(examples))
                Check(ScenePackage.Open(folder).Manifest.Parameters.Count <= 32, "Bundled example: " + folder);
    }
}
