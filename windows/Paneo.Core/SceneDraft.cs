using System;
using System.IO;
using System.Linq;

namespace Paneo.Core;

// Only an immutable copy of an edit goes to the preview renderer. The library,
// desktop groups and their active JS remain untouched until the user imports it.
public sealed class SceneDraft : IDisposable
{
    sealed class History
    {
        public string Latest, Previous;
    }

    readonly string source, versions, historyFile;
    readonly History history;
    string pending;
    public string Folder { get; }
    public string Entry => Path.Combine(Folder, "scene.js");
    public string Stamp => string.Join("/", ScenePackage.Filenames.Select(name =>
    {
        var file = new FileInfo(Path.Combine(Folder, name));
        return file.Exists ? file.Length + ":" + file.LastWriteTimeUtc.Ticks : "-";
    }));
    public string LastSeen { get; private set; }

    public SceneDraft(string root, Media original)
    {
        if (original.Type != "scene" || !Guid.TryParseExact(original.Id, "N", out _))
            throw new InvalidDataException("Scene ID");
        source = Path.GetDirectoryName(original.Path);
        Folder = Path.Combine(root, "Edits", original.Id);
        versions = Path.Combine(root, "Versions", original.Id);
        Directory.CreateDirectory(versions);
        historyFile = Path.Combine(versions, "history.json");
        history = Files.Load<History>(historyFile);
        if (!Directory.Exists(Folder))
        {
            string copy = ScenePackage.Open(source).Install(Path.GetDirectoryName(Folder));
            Directory.Move(Path.GetDirectoryName(copy), Folder);
        }
        CheckFolder();
    }

    void CheckFolder()
    {
        if ((File.GetAttributes(Folder) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException(Folder);
    }

    string Version(string name)
    {
        if (!Guid.TryParseExact(name, "N", out _)) throw new InvalidDataException("Scene version");
        return Path.Combine(versions, name);
    }

    void Discard(string name)
    {
        if (name == null || name == history.Latest || name == history.Previous) return;
        var path = Version(name);
        if (!Directory.Exists(path) || (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return;
        // Never recursively delete an edit or a user-supplied tree.
        foreach (var file in ScenePackage.Filenames) File.Delete(Path.Combine(path, file));
        if (!Directory.EnumerateFileSystemEntries(path).Any()) Directory.Delete(path);
    }

    public Media Stage()
    {
        LastSeen = Stamp;
        CheckFolder();
        var package = ScenePackage.Open(Folder);
        var path = package.Install(versions);
        Discard(pending);
        pending = Path.GetFileName(Path.GetDirectoryName(path));
        return Media.FromScene(path, package.Manifest);
    }

    public void Presented()
    {
        if (pending == null) return;
        if (history.Latest != null && ScenePackage.Open(Version(history.Latest)).SameAs(ScenePackage.Open(Version(pending))))
        {
            Discard(pending);
            pending = null;
            return;
        }
        var obsolete = history.Previous;
        history.Previous = history.Latest;
        history.Latest = pending;
        pending = null;
        Files.Save(historyFile, history);
        Discard(obsolete);
    }

    public ScenePackage Confirmed()
    {
        if (history.Latest == null) return null;
        var latest = ScenePackage.Open(Version(history.Latest));
        return latest.SameAs(ScenePackage.Open(Folder)) ? latest : null;
    }

    public bool Restore(Func<bool> confirm)
    {
        CheckFolder();
        var latest = ScenePackage.Open(history.Latest == null ? source : Version(history.Latest));
        bool isLatest = false;
        try { isLatest = latest.SameAs(ScenePackage.Open(Folder)); }
        catch (Exception ex) when (ex is IOException || ex is InvalidDataException ||
            ex is Newtonsoft.Json.JsonException || ex is ArgumentException) { }
        var chosen = !isLatest ? latest : ScenePackage.Open(history.Previous == null ? source : Version(history.Previous));
        if ((isLatest && chosen.SameAs(latest)) || !confirm()) return false;
        var staged = Path.GetDirectoryName(chosen.Install(Path.GetDirectoryName(Folder)));
        var backup = Folder + ".backup-" + Guid.NewGuid().ToString("N");
        Directory.Move(Folder, backup);
        try { Directory.Move(staged, Folder); }
        catch { Directory.Move(backup, Folder); throw; }
        LastSeen = null;
        return true;
    }

    public void Dispose()
    {
        Discard(pending);
        pending = null;
    }
}
