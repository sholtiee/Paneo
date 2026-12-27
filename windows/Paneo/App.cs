using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using Paneo.Core;
using Forms = System.Windows.Forms;

namespace Paneo;

internal sealed partial class Shell : Window
{
    static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Paneo");
    static readonly string Preferences = Path.Combine(Root, "settings.json");
    readonly Settings state;
    readonly Forms.NotifyIcon tray = new Forms.NotifyIcon();
    readonly DispatcherTimer timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
    readonly StackPanel menu = new StackPanel();
    readonly StackPanel body = new StackPanel();
    readonly ScrollViewer scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    readonly TextBlock notice = new TextBlock { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(28, 8, 28, 12) };
    readonly List<(string name, string icon, Action build)> pages = new List<(string, string, Action)>();
    int current;
    bool exiting;

    [STAThread]
    public static void Main(string[] args)
    {
        using var single = new Mutex(true, @"Local\PaneoDesktop-v1", out bool owner);
        using var activate = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\PaneoActivate-v1");
        if (!owner) { activate.Set(); return; }
        try
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            var shell = new Shell();
            app.DispatcherUnhandledException += (_, e) => { shell.Notify(e.Exception.Message); e.Handled = true; };
            shell.timer.Tick += (_, __) => { if (activate.WaitOne(0)) shell.Reveal(); };
            shell.Show();
            if (args.Contains("--tray") || shell.state.StartHidden) shell.Hide();
            app.Run();
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "Paneo", MessageBoxButton.OK, MessageBoxImage.Error); }
    }

    Shell()
    {
        state = Files.Load<Settings>(Preferences);
        if (state.Version != 1) throw new InvalidDataException(Preferences);
        Title = "Paneo";
        Width = 1080; Height = 760; MinWidth = 750; MinHeight = 530;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
        FontSize = 14; Background = Surface; Foreground = Ink;
        var grid = new DockPanel();
        var side = new Border { Width = 213, Background = Solid("#E8EFF8"), Padding = new Thickness(14),
            Child = new ScrollViewer { Content = menu, VerticalScrollBarVisibility = ScrollBarVisibility.Auto } };
        DockPanel.SetDock(side, Dock.Left);
        grid.Children.Add(side);
        DockPanel.SetDock(notice, Dock.Bottom);
        grid.Children.Add(notice);
        body.Margin = new Thickness(28, 24, 28, 24);
        scroll.Content = body;
        grid.Children.Add(scroll);
        Content = grid;
        tray.Text = "Paneo";
        tray.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Forms.Application.ExecutablePath);
        tray.DoubleClick += (_, __) => Reveal();
        tray.Visible = true;
        Closing += (_, e) => { if (!exiting) { e.Cancel = true; Hide(); } };
        Application.Current.SessionEnding += (_, __) => Quit();
        SourceInitialized += (_, __) =>
        {
            LoadWindows();
            LoadPersonalization();
            LoadDesktop();
            Refresh();
            timer.Start();
        };
    }

    void Reveal()
    {
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }

    void Quit()
    {
        if (exiting) return;
        exiting = true;
        timer.Stop();
        try
        {
            try { StopPersonalization(); }
            finally { StopWindows(); StopDesktop(); Save(); }
        }
        finally { tray.Visible = false; tray.Dispose(); Application.Current.Shutdown(); }
    }

    string L(string en, string ru) => state.Local(en, ru);
    void Notify(string message) { notice.Text = message; notice.Foreground = Ink; }
    void Save() => Files.Save(Preferences, state);

    void Refresh()
    {
        pages.Clear();
        DesktopPages();
        WindowPages();
        PersonalizationPages();
        pages.Add((L("Preferences", "Настройки"), "\uE713", PreferencesPage));
        TrayMenu();
        Navigate(Math.Min(current, pages.Count - 1));
    }

    void Navigate(int index)
    {
        LeaveDesktop();
        current = index;
        menu.Children.Clear();
        var logo = Label("Paneo", 27, true);
        logo.Margin = new Thickness(12, 12, 0, 24);
        menu.Children.Add(logo);
        for (int i = 0; i < pages.Count; i++)
        {
            int target = i;
            var b = Btn("", () => Navigate(target), current == target);
            Named(b, pages[i].name);
            b.Content = Row(new TextBlock { FontFamily = new FontFamily("Segoe MDL2 Assets"), Text = pages[i].icon, Margin = new Thickness(0, 3, 10, 0) },
                new TextBlock { Text = pages[i].name });
            b.HorizontalContentAlignment = HorizontalAlignment.Left;
            b.Margin = new Thickness(0, 2, 0, 2);
            if (current != target) b.Background = Brushes.Transparent;
            menu.Children.Add(b);
        }
        body.Children.Clear();
        body.Children.Add(Label(pages[current].name, 26, true));
        pages[current].build();
        scroll.ScrollToTop();
    }

    void TrayMenu()
    {
        var old = tray.ContextMenuStrip;
        var context = new Forms.ContextMenuStrip();
        context.Items.Add(L("Open Paneo", "Открыть Paneo"), null, (_, __) => Reveal());
        DesktopTray(context);
        context.Items.Add(L("Exit", "Выйти"), null, (_, __) => Quit());
        tray.ContextMenuStrip = context;
        old?.Dispose();
    }

    void PreferencesPage()
    {
        Add(Card(Label(L("Language", "Язык"), 16, true),
            Choice(new[] { "System / Системный", "English", "Русский" }, Array.IndexOf(new[] { "system", "en", "ru" }, state.Language),
                i => { state.Language = new[] { "system", "en", "ru" }[i]; Save(); Refresh(); }),
            Toggle(L("Start minimized to tray", "Запускать в области уведомлений"), state.StartHidden,
                v => { state.StartHidden = v; Save(); })));
        Add(Card(Label("Paneo 0.2.0  ·  Windows x64", 16, true),
            Label(L("Close the window to keep Paneo running. To quit, choose Exit from the tray icon.", "При закрытии окна Paneo остаётся в области уведомлений. Для завершения выберите «Выйти» в меню значка.")),
            Wrap(Btn(L("Open data folder", "Папка данных"), () => { Save(); Process.Start("explorer.exe", "\"" + Root + "\""); }),
                Btn(L("Exit Paneo", "Выйти из Paneo"), Quit))));
    }

    partial void LoadWindows();
    partial void WindowPages();
    partial void StopWindows();
    partial void LoadPersonalization();
    partial void PersonalizationPages();
    partial void StopPersonalization();
    partial void LoadDesktop();
    partial void DesktopPages();
    partial void DesktopTray(Forms.ContextMenuStrip context);
    partial void LeaveDesktop();
    partial void StopDesktop();
}
