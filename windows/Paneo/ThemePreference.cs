using System.Collections.Generic;

namespace Paneo;

// Only application colors. No changes to the user's global Windows theme.
public sealed class ThemePreference
{
    public string Mode { get; set; } = "system";
    public static readonly string[] Modes = { "system", "light", "dark", "contrast" };

    public string Resolve(bool systemDark, bool highContrast) =>
        highContrast ? "windows-contrast" :
        Mode == "dark" || Mode == "light" || Mode == "contrast" ? Mode :
        systemDark ? "dark" : "light";

    public static bool Compact(double width) => width < 910;

    public static IReadOnlyDictionary<string, string> Palette(string mode)
    {
        bool dark = mode == "dark", contrast = mode == "contrast";
        string Pick(string day, string night, string accessible) => contrast ? accessible : dark ? night : day;
        return new Dictionary<string, string>
        {
            ["Paper"] = Pick("#F5F7FB", "#15191F", "#000000"),
            ["Rail"] = Pick("#EAF0F8", "#191F28", "#000000"),
            ["Card"] = Pick("#FFFFFF", "#202732", "#000000"),
            ["Ink"] = Pick("#172D49", "#F1F4FA", "#FFFFFF"),
            ["Line"] = Pick("#DCE4EF", "#384250", "#FFFFFF"),
            ["Field"] = Pick("#FFFFFF", "#161D27", "#000000"),
            ["Outline"] = Pick("#7989A0", "#8495AC", "#FFFFFF"),
            ["Button"] = Pick("#E8EFF9", "#303C4D", "#000000"),
            ["Hover"] = Pick("#D8E6FC", "#3B4D65", "#202020"),
            ["Accent"] = Pick("#185BC3", "#94BEFF", "#FFFF00"),
            ["OnAccent"] = Pick("#FFFFFF", "#0B1930", "#000000"),
            ["Focus"] = Pick("#093777", "#BAD7FF", "#00FFFF"),
            ["DisabledInk"] = Pick("#53657E", "#BBCAEA", "#FFFFFF"),
            ["Map"] = Pick("#EAF1FD", "#263446", "#000000")
        };
    }
}
