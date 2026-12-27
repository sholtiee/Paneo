using System;
using System.Globalization;
using System.IO;
using System.Text;
using Newtonsoft.Json;
using Newtonsoft.Json.Serialization;

namespace Paneo.Core;

public sealed partial class Settings
{
    public int Version { get; set; } = 1;
    public string Language { get; set; } = "system";
    public bool StartHidden { get; set; }
    [JsonIgnore]
    public bool Russian => Language == "ru" ||
        (Language == "system" && CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ru");
    public string Local(string en, string ru) => Russian ? ru : en;
}

public static class Files
{
    private static readonly JsonSerializerSettings Format = new JsonSerializerSettings
    {
        ContractResolver = new DefaultContractResolver
        {
            NamingStrategy = new CamelCaseNamingStrategy { ProcessDictionaryKeys = false }
        },
        MaxDepth = 32,
        NullValueHandling = NullValueHandling.Ignore,
        ObjectCreationHandling = ObjectCreationHandling.Replace,
        DateParseHandling = DateParseHandling.None
    };
    public static string Json(object value) => JsonConvert.SerializeObject(value, Format);
    public static T Parse<T>(string text) => JsonConvert.DeserializeObject<T>(text, Format);
    public static T Copy<T>(T value) => Parse<T>(Json(value));

    public static T Load<T>(string path) where T : class, new()
    {
        if (!File.Exists(path)) return new T();
        if (new FileInfo(path).Length > 16 * 1024 * 1024) throw new InvalidDataException(path);
        return Parse<T>(File.ReadAllText(path)) ?? throw new InvalidDataException(path);
    }

    public static void Save(string path, object value)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(path)));
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".new";
        try
        {
            File.WriteAllText(temp, Json(value), new UTF8Encoding(false));
            if (File.Exists(path)) File.Replace(temp, path, null);
            else File.Move(temp, path);
        }
        finally { if (File.Exists(temp)) File.Delete(temp); }
    }
}
