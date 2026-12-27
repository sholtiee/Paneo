using System;
using System.IO;
using Paneo.Core;

partial class Tests
{
    static int checks;
    static void Check(bool success, string message)
    {
        if (!success) throw new Exception(message);
        ++checks;
    }

    static void Main()
    {
        var temp = Directory.CreateTempSubdirectory("paneo-tests-").FullName;
        try
        {
            var path = Path.Combine(temp, "Настройки.json");
            var state = Files.Load<Settings>(path);
            Check(state.Language == "system", "Language follows system on first run");
            state.Language = "ru";
            Files.Save(path, state);
            Check(Files.Load<Settings>(path).Russian, "Russian choice survives restart");
            state.Language = "en";
            Files.Save(path, state);
            Check(!Files.Load<Settings>(path).Russian, "Atomic replacement");
            Themes(temp);
            Windows();
            Displays();
            Personalization();
            Wallpapers(temp);
            Console.WriteLine($"Passed {checks} synthetic assertions");
        }
        finally { Directory.Delete(temp, true); }
    }

    static partial void Windows();
    static partial void Personalization();
    static partial void Wallpapers(string temp);
}
