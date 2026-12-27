using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace Paneo.Core;

public sealed class SceneParameter
{
    public string Id, Type, Label, LabelRu;
    public double Min, Max, Step;
    public JToken Default;
}

public sealed class Manifest
{
    public int SchemaVersion;
    public string Id, Name, NameRu, Description, DescriptionRu, Entry, Preview;
    public List<SceneParameter> Parameters = new List<SceneParameter>();

    public static bool Color(string value) => value != null && Regex.IsMatch(value, @"\A#[0-9a-fA-F]{6}\z");
    static bool Numeric(JToken value) => value != null && (value.Type == JTokenType.Float || value.Type == JTokenType.Integer) &&
        Math.Abs(value.Value<double>()) <= 1_000_000;

    public static Manifest Read(string json)
    {
        if (Encoding.UTF8.GetByteCount(json) > 65536) throw new InvalidDataException("manifest.json");
        using var reader = new JsonTextReader(new StringReader(json)) { MaxDepth = 8, DateParseHandling = DateParseHandling.None };
        var root = JObject.Load(reader, new JsonLoadSettings { DuplicatePropertyNameHandling = DuplicatePropertyNameHandling.Error });
        if (reader.Read() || root["schemaVersion"]?.Type != JTokenType.Integer || root["name"]?.Type != JTokenType.String ||
            root["id"]?.Type != JTokenType.String || (root["parameters"] != null && !(root["parameters"] is JArray)))
            throw new InvalidDataException("manifest.json");
        var m = root.ToObject<Manifest>();
        if (m.SchemaVersion != 1 || !Regex.IsMatch(m.Id ?? "", @"\A[a-z][a-z0-9._-]{0,63}\z") ||
            m.Entry != "scene.js" || m.Preview != "preview.png" || string.IsNullOrWhiteSpace(m.Name) || m.Name.Length > 80 ||
            m.NameRu?.Length > 80 || m.Description?.Length > 512 || m.DescriptionRu?.Length > 512 || m.Parameters == null ||
            m.Parameters.Count > 32) throw new InvalidDataException("manifest.json");
        var ids = new HashSet<string>();
        for (int i = 0; i < m.Parameters.Count; i++)
        {
            var p = m.Parameters[i];
            var raw = root["parameters"][i] as JObject;
            if (p == null || raw == null || !Regex.IsMatch(p.Id ?? "", @"\A[a-zA-Z][a-zA-Z0-9_]{0,31}\z") ||
                p.Id == "constructor" || p.Id == "prototype" || !ids.Add(p.Id) || string.IsNullOrWhiteSpace(p.Label) ||
                p.Label.Length > 80 || p.LabelRu?.Length > 80 || p.Default == null || raw["label"]?.Type != JTokenType.String)
                throw new InvalidDataException("parameters");
            bool ok = p.Type switch
            {
                "number" => Numeric(raw["min"]) && Numeric(raw["max"]) && Numeric(raw["step"]) && p.Step > 0 &&
                    Numeric(p.Default) && p.Min <= (double)p.Default && (double)p.Default <= p.Max,
                "boolean" => p.Default.Type == JTokenType.Boolean,
                "color" => p.Default.Type == JTokenType.String && Color((string)p.Default),
                _ => false
            };
            if (!ok) throw new InvalidDataException(p.Id);
        }
        return m;
    }
}

public sealed class ScenePackage
{
    static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
    static readonly Dictionary<string, int> Limits = new Dictionary<string, int>
    {
        ["scene.js"] = 512 * 1024, ["manifest.json"] = 64 * 1024, ["preview.png"] = 2 * 1024 * 1024
    };
    internal static IEnumerable<string> Filenames => Limits.Keys;
    public bool SameAs(ScenePackage other) => Filenames.All(name => files[name].SequenceEqual(other.files[name]));
    public Manifest Manifest { get; private set; }
    readonly Dictionary<string, byte[]> files = new Dictionary<string, byte[]>();

    void Take(string name, Stream input)
    {
        if (!Limits.TryGetValue(name, out int limit) || files.ContainsKey(name)) throw new InvalidDataException(name);
        using var result = new MemoryStream();
        var chunk = new byte[8192];
        int n;
        while ((n = input.Read(chunk, 0, chunk.Length)) > 0)
        {
            if (result.Length + n > limit) throw new InvalidDataException(name);
            result.Write(chunk, 0, n);
        }
        if (result.Length == 0) throw new InvalidDataException(name);
        files[name] = result.ToArray();
    }

    public static ScenePackage Open(string path)
    {
        var scene = new ScenePackage();
        if (Directory.Exists(path))
        {
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new InvalidDataException(path);
            foreach (var file in Directory.EnumerateFileSystemEntries(path))
            {
                if ((File.GetAttributes(file) & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != 0)
                    throw new InvalidDataException(file);
                using var input = File.OpenRead(file);
                scene.Take(Path.GetFileName(file), input);
            }
        }
        else
        {
            using var input = File.OpenRead(path);
            if (input.Length > 3 * 1024 * 1024) throw new InvalidDataException(path);
            RejectEncrypted(input);
            using var zip = new ZipArchive(input, ZipArchiveMode.Read);
            if (zip.Entries.Count != 3) throw new InvalidDataException(path);
            foreach (var entry in zip.Entries)
            {
                if (!Limits.TryGetValue(entry.FullName, out int max) || entry.Length > max)
                    throw new InvalidDataException(entry.FullName);
                using var stream = entry.Open();
                scene.Take(entry.FullName, stream);
                if (scene.files[entry.FullName].Length != entry.Length) throw new InvalidDataException(entry.FullName);
            }
        }
        if (scene.files.Count != 3) throw new InvalidDataException(path);
        scene.Manifest = Manifest.Read(Utf8.GetString(scene.files["manifest.json"]).TrimStart('\uFEFF'));
        if (string.IsNullOrWhiteSpace(Utf8.GetString(scene.files["scene.js"]))) throw new InvalidDataException("scene.js");
        var png = scene.files["preview.png"];
        int Dimension(int i) => (png[i] << 24) | (png[i + 1] << 16) | (png[i + 2] << 8) | png[i + 3];
        if (png.Length < 33 || !png.Take(8).SequenceEqual(new byte[] { 137, 80, 78, 71, 13, 10, 26, 10 }) ||
            Encoding.ASCII.GetString(png, 12, 4) != "IHDR" || Dimension(16) < 1 || Dimension(16) > 2048 ||
            Dimension(20) < 1 || Dimension(20) > 2048) throw new InvalidDataException("preview.png");
        return scene;
    }

    // ZipArchive on Framework doesn't expose encryption flags. Accept plain single-disk
    // packages only; never use archive-supplied names for extraction.
    static void RejectEncrypted(Stream stream)
    {
        using var reader = new BinaryReader(stream, Encoding.UTF8, true);
        var data = reader.ReadBytes((int)stream.Length);
        stream.Position = 0;
        int U16(int n) => BitConverter.ToUInt16(data, n);
        int U32(int n) => BitConverter.ToInt32(data, n);
        int e = data.Length - 22;
        while (e >= 0 && (U32(e) != 0x06054b50 || e + 22 + U16(e + 20) != data.Length)) e--;
        if (e < 0 || U32(e + 4) != 0 || U16(e + 10) != 3) throw new InvalidDataException("ZIP");
        int pos = U32(e + 16);
        for (int i = 0; i < 3; i++)
        {
            if (pos < 0 || pos > e - 46 || U32(pos) != 0x02014b50) throw new InvalidDataException("ZIP");
            int attributes = U32(pos + 38);
            int type = (attributes >> 16) & 0xF000;
            if ((type != 0 && type != 0x8000) || (attributes & (int)FileAttributes.ReparsePoint) != 0)
                throw new InvalidDataException("ZIP");
            int offset = U32(pos + 42);
            if (offset < 0 || offset > pos - 30 || U32(offset) != 0x04034b50 || ((U16(pos + 8) | U16(offset + 6)) & 0x41) != 0)
                throw new InvalidDataException("ZIP");
            pos += 46 + U16(pos + 28) + U16(pos + 30) + U16(pos + 32);
        }
        if (pos != e) throw new InvalidDataException("ZIP");
    }

    public string Install(string library)
    {
        Directory.CreateDirectory(library);
        var directory = Path.Combine(library, Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(directory);
        try
        {
            foreach (var name in Limits.Keys) File.WriteAllBytes(Path.Combine(directory, name), files[name]);
            return Path.Combine(directory, "scene.js");
        }
        catch { Directory.Delete(directory, true); throw; }
    }
}
