using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Microsoft.Win32;
using Paneo.Core;

namespace Paneo;

internal sealed partial class Shell
{
    readonly string themeFile = Path.Combine(Root, "theme.json");
    ThemePreference preference;
    readonly Border rail = new Border();
    bool compact;

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr handle, int attribute, ref int enabled, int size);

    static bool DarkWindows()
    {
        try
        {
            return Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
                "AppsUseLightTheme", 1) is int value && value == 0;
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException || ex is System.Security.SecurityException || ex is IOException)
        { return false; }
    }

    void LoadTheme()
    {
        try { preference = Files.Load<ThemePreference>(themeFile); }
        catch (Exception ex) when (ex is IOException || ex is Newtonsoft.Json.JsonException || ex is InvalidDataException)
        { preference = new ThemePreference(); }

        var styles = new ResourceDictionary { Source = new Uri("/Paneo;component/Controls.xaml", UriKind.Relative) };
        Application.Current.Resources.MergedDictionaries.Add(styles);
        SetResourceReference(BackgroundProperty, "Paper");
        SetResourceReference(ForegroundProperty, "Ink");
        rail.SetResourceReference(Border.BackgroundProperty, "Rail");
        ApplyTheme();
        SourceInitialized += (_, __) => ApplyTheme();
        SystemEvents.UserPreferenceChanged += OnSystemColor;
        SystemParameters.StaticPropertyChanged += OnHighContrast;
        Closed += (_, __) =>
        {
            SystemEvents.UserPreferenceChanged -= OnSystemColor;
            SystemParameters.StaticPropertyChanged -= OnHighContrast;
        };
    }

    void OnSystemColor(object sender, UserPreferenceChangedEventArgs args) => QueueThemeUpdate();
    void OnHighContrast(object sender, PropertyChangedEventArgs args)
    {
        if (args.PropertyName == nameof(SystemParameters.HighContrast)) QueueThemeUpdate();
    }
    void QueueThemeUpdate()
    {
        if (!Dispatcher.HasShutdownStarted) Dispatcher.BeginInvoke(new Action(() => { if (!exiting) ApplyTheme(); }));
    }

    void ApplyTheme()
    {
        var mode = preference.Resolve(DarkWindows(), SystemParameters.HighContrast);
        var resources = Application.Current.Resources;
        foreach (var color in ThemePreference.Palette(mode))
        {
            Brush brush = mode != "windows-contrast" ? Solid(color.Value) : color.Key switch
            {
                "Ink" or "Outline" or "Line" or "Focus" => SystemColors.WindowTextBrush,
                "DisabledInk" => SystemColors.GrayTextBrush,
                "Accent" => SystemColors.HighlightBrush,
                "OnAccent" => SystemColors.HighlightTextBrush,
                _ => SystemColors.WindowBrush
            };
            resources[color.Key] = brush;
        }
        var handle = new WindowInteropHelper(this).Handle;
        if (handle == IntPtr.Zero) return;
        int dark = mode == "dark" || mode == "contrast" ? 1 : 0;
        // The title bar belongs to this window only. Windows 10 used attribute 19.
        if (DwmSetWindowAttribute(handle, 20, ref dark, 4) < 0)
            DwmSetWindowAttribute(handle, 19, ref dark, 4);
    }

    UIElement ThemeControls()
    {
        var picker = Choice(new[] { L("System", "Системная"), L("Light", "Светлая"),
            L("Dark", "Тёмная"), L("High contrast", "Высокая контрастность") },
            Array.IndexOf(ThemePreference.Modes, preference.Mode), i =>
            {
                preference.Mode = ThemePreference.Modes[i];
                Files.Save(themeFile, preference);
                ApplyTheme();
            }, 250);
        return Card(Label(L("Paneo theme", "Тема Paneo"), 16, true), picker,
            Label(L("Windows high contrast always takes priority. Press F6 to switch between navigation and the page.",
                "Режим высокой контрастности Windows всегда имеет приоритет. Нажмите F6 для перехода между меню и страницей.")));
    }

    void ArrangeRail(double width)
    {
        compact = ThemePreference.Compact(width);
        rail.Width = compact ? 76 : 218;
        rail.Padding = new Thickness(compact ? 8 : 13, 14, compact ? 8 : 13, 14);
        body.Margin = compact ? new Thickness(14) : new Thickness(28, 24, 28, 24);
        if (menu.Children.Count == 0) return;
        var logo = (TextBlock)menu.Children[0];
        logo.Text = compact ? "P" : "Paneo";
        logo.HorizontalAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Left;
        logo.Margin = new Thickness(compact ? 0 : 12, 8, 0, 20);
        for (int i = 1; i < menu.Children.Count; ++i)
        {
            var button = (Button)menu.Children[i];
            var content = (StackPanel)button.Content;
            ((TextBlock)content.Children[0]).Margin = new Thickness(0, 2, compact ? 0 : 10, 0);
            content.Children[1].Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
            button.HorizontalContentAlignment = compact ? HorizontalAlignment.Center : HorizontalAlignment.Left;
            button.Padding = new Thickness(compact ? 5 : 10, 9, compact ? 5 : 10, 9);
        }
    }

    void FocusMenu(int index)
    {
        if (index >= 0 && index < pages.Count)
        {
            var button = (Button)menu.Children[index + 1];
            button.Focus();
            button.BringIntoView();
        }
    }

    void NavigationKeys(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.F6)
        {
            if (menu.IsKeyboardFocusWithin) body.MoveFocus(new TraversalRequest(FocusNavigationDirection.First));
            else FocusMenu(current);
            e.Handled = true;
            return;
        }
        if (!menu.IsKeyboardFocusWithin || !(Keyboard.FocusedElement is Button button)) return;
        int index = menu.Children.IndexOf(button) - 1;
        switch (e.Key)
        {
            case Key.Up: FocusMenu((index + pages.Count - 1) % pages.Count); break;
            case Key.Down: FocusMenu((index + 1) % pages.Count); break;
            case Key.Home: FocusMenu(0); break;
            case Key.End: FocusMenu(pages.Count - 1); break;
            default: return;
        }
        e.Handled = true;
    }
}
