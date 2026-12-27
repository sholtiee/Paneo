using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using Paneo.Core;
using Forms = System.Windows.Forms;

namespace Paneo;

internal sealed partial class Shell
{
    static readonly string ScenesFolder = Path.Combine(Root, "Scenes");
    static readonly string Assets = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "Scenes");
    readonly Renderer renderer = new Renderer(Path.Combine(Root, "desktop.json"));
    readonly Renderer preview = new Renderer(Path.Combine(Root, "preview.json"));
    readonly Random random = new Random();
    readonly Dictionary<WallpaperGroup, DateTime> deadlines = new Dictionary<WallpaperGroup, DateTime>();
    int libraryIndex, editorIndex, planIndex, activeGroup;
    string selectedMedia, lastMinute;
    DisplayTopology monitors;
    readonly System.Windows.Threading.DispatcherTimer displayRefresh = new System.Windows.Threading.DispatcherTimer
        { Interval = TimeSpan.FromMilliseconds(350) };
    int profileIndex;
    TextBlock previewStatus;
    PreviewSurface previewSurface;
    SceneDraft draft;
    Action refreshDraft, beginEditing;
    bool draftInPreview;
    bool awaitingResult;
    PlaybackRecovery recovery;
    Media Selected => state.Library.FirstOrDefault(x => x.Id == selectedMedia);
    DesktopPlan Draft => state.Desktop;
    DesktopPlan playing;

    partial void DesktopPages()
    {
        libraryIndex = pages.Count;
        pages.Add((L("Library", "Библиотека"), "\uE8B9", LibraryPage));
        editorIndex = pages.Count;
        pages.Add((L("Wallpaper", "Обои"), "\uE771", EditorPage));
        planIndex = pages.Count;
        pages.Add((L("Displays", "Мониторы"), "\uE7F4", DisplaysPage));
        profileIndex = pages.Count;
        pages.Add((L("Profiles", "Профили"), "\uE716", ProfilesPage));
    }

    partial void LoadDesktop()
    {
        recovery = new PlaybackRecovery(state);
        string examples = Path.Combine(Assets, "Examples");
        if (!state.ExamplesInstalled && Directory.Exists(examples))
        {
            foreach (var dir in Directory.GetDirectories(examples))
            {
                try
                {
                    var item = Import(dir);
                    item.Example = true;
                }
                catch (Exception ex) { Notify(Detail(ex.Message)); }
            }
            state.ExamplesInstalled = true; Save();
        }
        selectedMedia = state.Library.FirstOrDefault()?.Id;
        monitors = Connected();
        monitors.Bind(state);
        Save();
        displayRefresh.Tick += (_, __) => RefreshDisplays();
        timer.Tick += (_, __) => DesktopTick();
        IsVisibleChanged += (_, __) => { if (!IsVisible) preview.Stop(); };
        AllowDrop = true;
        PreviewDragOver += (_, e) =>
        {
            if (!e.Data.GetDataPresent(DataFormats.FileDrop)) return;
            e.Effects = DragDropEffects.Copy; e.Handled = true;
        };
        Drop += (_, e) =>
        {
            if (e.Data.GetData(DataFormats.FileDrop) is string[] files) ImportAll(files);
        };
        if (state.LastGood != null && state.LastGood.Groups.Count != 0)
        {
            try { Play(Files.Copy(state.LastGood)); }
            catch (Exception ex) { Notify(Detail(ex.Message)); }
        }
    }

    partial void StopDesktop() { displayRefresh.Stop(); preview.Stop(); renderer.Stop(); draft?.Dispose(); }
    partial void LeaveDesktop()
    {
        preview.Stop();
        draft?.Dispose();
        draft = null;
        refreshDraft = beginEditing = null;
        draftInPreview = false;
        previewSurface?.Dispose();
        previewSurface = null;
        previewStatus = null;
    }

    partial void DesktopTray(Forms.ContextMenuStrip context)
    {
        context.Items.Add(state.Paused ? L("Resume wallpaper", "Продолжить показ") : L("Pause wallpaper", "Приостановить обои"),
            null, (_, __) => PauseDesktop());
        context.Items.Add(L("Restore Windows background", "Вернуть фон Windows"), null, (_, __) => StopWallpaper());
    }

    void PauseDesktop()
    {
        state.Paused = !state.Paused;
        if (playing != null) Play(playing);
        Save(); TrayMenu();
        if (current == libraryIndex) Navigate(current);
    }

    void StopWallpaper()
    {
        renderer.Stop(); playing = state.LastGood = state.Previous = null;
        awaitingResult = false; deadlines.Clear(); state.Paused = false;
        Save(); TrayMenu(); Notify(L("Windows background restored", "Возвращён фон Windows"));
    }

    void Play(DesktopPlan plan)
    {
        var config = plan.Config(state.Library, state.Paused, Connected());
        renderer.Update(config, IntPtr.Zero);
        if (!ReferenceEquals(plan, playing)) deadlines.Clear();
        playing = plan;
        recovery.Begin();
        awaitingResult = true;
        Notify(L("Loading wallpaper…", "Загружаем обои…"));
    }

    void ApplyPlan()
    {
        try
        {
            if (Draft.Groups.Count == 0) { StopWallpaper(); return; }
            Play(Draft.Freeze(state.Library));
            Save();
        }
        catch (Exception ex)
        {
            Notify(L("Check the playlist, times and overlapping monitors: ", "Проверьте плейлист, время и пересечение мониторов: ") + Detail(ex.Message));
        }
    }

    void DesktopTick()
    {
        if (preview.Poll() && previewStatus != null)
        {
            if (draftInPreview && preview.State == "playing") draft?.Presented();
            previewStatus.Text = preview.State == "error" ? L("Preview error: ", "Ошибка просмотра: ") + Detail(preview.Error) :
                preview.State == "loading" ? L("Loading…", "Загрузка…") :
                preview.State == "paused" ? L("Paused", "Пауза") :
                draftInPreview ? L("Draft · preview only", "Черновик · только предпросмотр") : L("Preview · muted", "Предпросмотр · без звука");
        }
        if (IsVisible && draft != null && draft.Stamp != draft.LastSeen) refreshDraft?.Invoke();

        if (renderer.Poll())
        {
            if (renderer.State == "stopped") awaitingResult = false;
            if (renderer.State == "error")
            {
                Notify(L("Wallpaper error: ", "Ошибка обоев: ") + Detail(renderer.Error));
                var fallback = recovery.Recover(playing);
                awaitingResult = false;
                if (fallback != null)
                {
                    playing = fallback;
                    deadlines.Clear();
                    renderer.Update(playing.Config(state.Library, state.Paused, Connected()), IntPtr.Zero);
                    awaitingResult = true;
                }
                else { renderer.Stop(); playing = null; }
                Save();
            }
            else if (renderer.State == "playing" || renderer.State == "paused")
            {
                recovery.Accept(playing); Save();
                awaitingResult = false;
                Notify(renderer.State == "paused" ? L("Paused", "Пауза") : L("Wallpaper applied", "Обои применены"));
            }
        }
        var now = DateTime.Now;
        string minute = now.ToString("yyyyMMddHHmm");
        if (lastMinute != minute)
        {
            lastMinute = minute;
            var profile = state.Profiles.FirstOrDefault(p => p.MatchesTime(now));
            if (profile != null) LaunchProfile(profile.Id);
        }
        if (playing == null || state.Paused || awaitingResult || renderer.State != "playing") return;
        bool advance = false;
        foreach (var group in playing.Groups.Where(g => g.Playlist.Count > 1))
        {
            if (deadlines.TryGetValue(group, out var end) && end > now) continue;
            if (deadlines.ContainsKey(group)) { group.Next(random); advance = true; }
            deadlines[group] = now.AddSeconds(Math.Max(5, group.Interval));
        }
        if (advance) Play(playing);
    }

    partial void DisplayChanged()
    {
        // A reconnect sends several WM_DEVICECHANGE/WM_DISPLAYCHANGE messages
        // before Screen.AllScreens and the monitor interfaces agree.
        if (exiting) return;
        displayRefresh.Stop();
        displayRefresh.Start();
    }

    void RefreshDisplays()
    {
        displayRefresh.Stop();
        var next = Connected();
        if (next.SameAs(monitors)) return;
        var chosen = state.Profiles.FirstOrDefault(p => next.JustConnected(p.Monitor, monitors));
        monitors = next;
        monitors.Bind(state);
        monitors.AnchorPlan(playing);
        Save();
        if (current == planIndex || current == mapIndex || (current == profileIndex && !body.IsKeyboardFocusWithin))
            Navigate(current);
        if (chosen != null) LaunchProfile(chosen.Id);
        else if (playing != null) Play(playing);
    }

    partial void ProfileShortcuts(List<(string id, string name)> entries)
    {
        foreach (var p in state.Profiles) entries.Add(("profile:" + p.Id, ProfileName(p)));
    }

    string ProfileName(Profile p) => state.Russian && p.NameRu != null ? p.NameRu : p.Name;

    partial void LaunchProfile(string id)
    {
        var p = state.Profiles.FirstOrDefault(x => x.Id == id);
        if (p == null) return;
        state.Paused = p.Pause;
        var plan = p.Plan ?? playing;
        if (plan != null && plan.Groups.Count > 0) Play(Files.Copy(plan));
        var layout = state.Layouts.FirstOrDefault(x => x.Id == p.Layout);
        if (layout != null) ApplyLayout(layout);
        if (p.Appearance.Count > 0) TestAppearance(p.Appearance);
        Save(); TrayMenu();
        Notify(L("Profile: ", "Профиль: ") + ProfileName(p));
    }

    void ProfilesPage()
    {
        var name = Named(Entry("", 210), L("Profile name", "Имя профиля"));
        Add(Card(Label(L("Profiles can start on a schedule, when a display connects, or from Hotkeys. Capture your current wallpaper groups and settings below.",
            "Профиль запускается по времени, при подключении монитора или сочетанием клавиш. Сохраните текущие группы и настройки обоев.")),
            Wrap(name, Btn(L("Create profile", "Создать профиль"), () =>
            {
                if (name.Text.Trim().Length == 0) return;
                state.Profiles.Add(new Profile { Name = name.Text.Trim(), Plan = Draft.Freeze(state.Library), Pause = state.Paused });
                Save(); Navigate(current);
            }, true))));
        var topology = Connected();
        foreach (var p in state.Profiles)
        {
            var hour = Entry(p.Schedule ?? "", 92);
            var devices = topology.Choices(new[] { p.Monitor });
            var layout = p.Layout; var display = topology.Anchor(p.Monitor);
            bool capture = p.Appearance.Count != 0, pause = p.Pause;
            Add(Card(Label(ProfileName(p), 17, true),
                Label(p.Plan == null ? L("Uses active wallpaper", "Текущие обои") : L("Saved groups: ", "Сохранено групп: ") + p.Plan.Groups.Count),
                Wrap(Label(L("Daily · HH:mm", "Ежедневно · ЧЧ:мм")), hour,
                    Choice(new[] { L("No monitor trigger", "Без подключения") }.Concat(devices.Select(id => DisplayText(topology, id))),
                        Array.IndexOf(devices, display) + 1, i => display = i == 0 ? null : devices[i - 1], 300),
                    Choice(new[] { L("No layout", "Без раскладки") }.Concat(state.Layouts.Select(x => x.Name)),
                        state.Layouts.FindIndex(x => x.Id == layout) + 1, i => layout = i == 0 ? null : state.Layouts[i - 1].Id)),
                Wrap(Toggle(L("Pause wallpaper", "Пауза обоев"), pause, v => pause = v),
                    Toggle(L("Include confirmed appearance", "Сохранить оформление Paneo"), capture, v => capture = v)),
                Wrap(Btn(L("Activate", "Включить"), () => LaunchProfile(p.Id), true),
                    Btn(L("Save current setup", "Запомнить настройки"), () =>
                    {
                        if (hour.Text != "" && !DateTime.TryParseExact(hour.Text, "HH:mm", System.Globalization.CultureInfo.InvariantCulture,
                            System.Globalization.DateTimeStyles.None, out _)) { Notify(L("Use HH:mm", "Введите ЧЧ:мм")); return; }
                        p.Schedule = hour.Text; p.Monitor = display; p.Layout = layout; p.Pause = pause;
                        p.Appearance = capture ? log.Changes.Where(c => !c.Pending && c.Key != "Tint").ToDictionary(c => c.Key, c => c.Applied)
                            : new Dictionary<string, string>();
                        p.Plan = Draft.Freeze(state.Library); Save(); Navigate(current);
                    }),
                    Btn(L("Delete", "Удалить"), () =>
                    {
                        state.Profiles.Remove(p); state.Hotkeys.Remove("profile:" + p.Id); Register(); Save(); Navigate(current);
                    }))));
        }
    }
}
