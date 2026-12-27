using System;
using System.IO;
using System.Linq;
using System.Xml.Linq;
using Paneo;
using Paneo.Core;

partial class Tests
{
    static double Luminance(string color)
    {
        double Channel(int offset)
        {
            double c = Convert.ToInt32(color.Substring(offset, 2), 16) / 255d;
            return c <= .04045 ? c / 12.92 : Math.Pow((c + .055) / 1.055, 2.4);
        }
        return .2126 * Channel(1) + .7152 * Channel(3) + .0722 * Channel(5);
    }

    static void Themes(string temp)
    {
        var path = Path.Combine(temp, "theme.json");
        var pref = Files.Load<ThemePreference>(path);
        Check(pref.Resolve(false, false) == "light" && pref.Resolve(true, false) == "dark", "Unconfigured theme follows OS");
        foreach (var mode in ThemePreference.Modes)
        {
            pref.Mode = mode;
            Files.Save(path, pref);
            var saved = Files.Load<ThemePreference>(path);
            Check(saved.Resolve(false, true) == "windows-contrast" && saved.Resolve(true, true) == "windows-contrast",
                "OS accessibility setting wins: " + mode);
            if (mode == "system") continue;
            Check(saved.Resolve(true, false) == mode && saved.Resolve(false, false) == mode,
                "Manual mode survives restart and OS changes");
        }
        Check(ThemePreference.Compact(600) && !ThemePreference.Compact(1080), "Adaptive menu fits narrow and normal windows");

        var controls = XDocument.Load(Path.Combine(AppContext.BaseDirectory, "Controls.xaml"));
        var references = controls.Descendants().Attributes().Select(a => a.Value)
            .Where(s => s.StartsWith("{DynamicResource ")).Select(s => s[17..^1]).Distinct().ToList();
        foreach (var mode in new[] { "light", "dark", "contrast" })
        {
            var palette = ThemePreference.Palette(mode);
            Check(references.Count > 0 && references.All(palette.ContainsKey), "All dynamic style colors defined for " + mode);
            void Readable(string text, string background, double threshold)
            {
                var a = Luminance(palette[text]);
                var b = Luminance(palette[background]);
                double ratio = (Math.Max(a, b) + .05) / (Math.Min(a, b) + .05);
                Check(ratio >= threshold, $"{mode}: {text} against {background}, ratio {ratio:F2}");
            }
            foreach (var background in new[] { "Card", "Rail", "Paper", "Button", "Hover", "Map", "Field" })
                Readable("Ink", background, mode == "contrast" ? 7 : 4.5);
            Readable("OnAccent", "Accent", mode == "contrast" ? 7 : 4.5);
            Readable("DisabledInk", "Field", 4.5);
            Readable("Focus", "Card", 3);
            Readable("Focus", "Rail", 3);
            Readable("Outline", "Field", 3);
        }
    }
}
