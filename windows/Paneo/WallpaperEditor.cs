using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using Paneo.Core;

namespace Paneo;

internal sealed partial class Shell
{
    static UIElement Scale(string name, double value, double min, double max, double step, Action<double> change)
    {
        var title = Label(name); title.Width = 178;
        var reading = Label(value.ToString("0.###")); reading.Width = 76;
        var slider = new Slider { Width = 220, Minimum = min, Maximum = max, TickFrequency = step,
            IsSnapToTickEnabled = true, Value = value, VerticalAlignment = VerticalAlignment.Center };
        slider.ValueChanged += (_, e) =>
        {
            double next = Math.Round(e.NewValue, 6);
            reading.Text = next.ToString("0.###");
            change(next);
        };
        return Wrap(title, slider, reading);
    }

    void EditorPage()
    {
        var item = Selected;
        if (item == null)
        {
            Add(Card(Label(L("Select a wallpaper first.", "Сначала выберите обои.")),
                Btn(L("Open library", "Открыть библиотеку"), () => Navigate(libraryIndex), true)));
            return;
        }

        var e = item.Settings;
        var surface = new PreviewSurface { Height = 210, VerticalAlignment = VerticalAlignment.Center };
        previewSurface = surface;
        previewStatus = Label(L("Preview is muted. Apply changes to hear video audio.", "Предпросмотр без звука. Примените обои, чтобы услышать звук."));
        var previewPanel = Col(PanelBorder(surface, "Field"), previewStatus);
        previewPanel.Visibility = Visibility.Collapsed;

        void Preview()
        {
            previewPanel.Visibility = Visibility.Visible;
            Dispatcher.BeginInvoke(new Action(() =>
            {
                if (surface != previewSurface || !surface.IsLoaded || surface.Handle == IntPtr.Zero) return;
                try
                {
                    draftInPreview = false;
                    var candidate = draft?.Stage() ?? item;
                    if (draft != null)
                    {
                        candidate.Settings.Cursor = item.Settings.Cursor;
                        candidate.Settings.Speed = item.Settings.Speed;
                        candidate.Settings.Fps = item.Settings.Fps;
                        candidate.Settings.AutoFps = item.Settings.AutoFps;
                        candidate.Settings.ResolutionScale = item.Settings.ResolutionScale;
                        foreach (var param in candidate.Scene.Parameters)
                        {
                            var old = item.Scene.Parameters.FirstOrDefault(x => x.Id == param.Id);
                            if (old != null && old.Type == param.Type && old.Min == param.Min && old.Max == param.Max &&
                                Newtonsoft.Json.Linq.JToken.DeepEquals(old.Default, param.Default))
                                candidate.Settings.Parameters[param.Id] = item.Settings.Parameters[param.Id];
                        }
                    }
                    var plan = new DesktopPlan { Groups = { new WallpaperGroup { Playlist = { candidate.Id } } } };
                    preview.Update(plan.Config(new[] { candidate }, false, Connected(), true), surface.Handle);
                    draftInPreview = draft != null;
                    previewStatus.Text = L("Loading…", "Загрузка…");
                }
                catch (Exception ex) { previewStatus.Text = Detail(ex.Message); }
            }), System.Windows.Threading.DispatcherPriority.Loaded);
        }

        void SetGroup()
        {
            if (Draft.Groups.Count == 0) Draft.Groups.Add(new WallpaperGroup());
            activeGroup = Math.Max(0, Math.Min(Draft.Groups.Count - 1, activeGroup));
            var group = Draft.Groups[activeGroup];
            group.Playlist = new List<string> { item.Id }; group.Index = 0;
            Save();
        }

        Add(Card(Choice(state.Library.Select(x => x.Title(state.Russian)), state.Library.IndexOf(item), i =>
            { selectedMedia = state.Library[i].Id; Navigate(current); }, 295),
            Label(item.Path, 12),
            Wrap(Btn(L("Preview", "Просмотр"), Preview),
                Btn(L("Apply to selected group", "Применить к группе"), () => { SetGroup(); ApplyPlan(); }, true),
                Btn(L("Choose displays", "Выбрать мониторы"), () => { SetGroup(); Navigate(planIndex); })),
            Wrap(Toggle(L("Favorite", "В избранном"), item.Favorite, b => { item.Favorite = b; Save(); }),
                Btn(L("Remove from library", "Убрать из библиотеки"), () => RemoveMedia(item))),
            previewPanel));

        if (item.Scene != null)
        {
            var scene = item.Scene;
            var parameters = Col(Label(L("Scene settings", "Параметры сцены"), 17, true),
                Label(state.Russian ? scene.DescriptionRu ?? scene.Description : scene.Description));
            foreach (var p in scene.Parameters)
            {
                string name = state.Russian ? p.LabelRu ?? p.Label : p.Label;
                var value = e.Parameters.TryGetValue(p.Id, out var saved) ? saved : p.Default;
                if (p.Type == "number") parameters.Children.Add(Scale(name, (double)value, p.Min, p.Max, p.Step, v => e.Parameters[p.Id] = v));
                else if (p.Type == "boolean") parameters.Children.Add(Toggle(name, (bool)value, v => e.Parameters[p.Id] = v));
                else
                {
                    var field = Entry((string)value, 128);
                    var swatch = new Border { Width = 24, Height = 24, Background = Solid(field.Text) };
                    field.TextChanged += (_, __) =>
                    {
                        if (Manifest.Color(field.Text)) { e.Parameters[p.Id] = field.Text; swatch.Background = Solid(field.Text); }
                        else swatch.Background = System.Windows.Media.Brushes.Transparent;
                    };
                    field.LostFocus += (_, __) => field.Text = (string)e.Parameters[p.Id];
                    parameters.Children.Add(Wrap(Label(name), field, swatch));
                }
            }
            var saveDraft = Btn(L("Save as new wallpaper", "Сохранить как новые обои"), PublishDraft);
            var restoreDraft = Btn(L("Recover sources", "Вернуть исходники"), () =>
            {
                if (draft != null && draft.Restore(() => MessageBox.Show(this,
                    L("Restore the previous working sources? Current edits will remain in a separate backup folder. Close the editor first.",
                      "Вернуть предыдущие рабочие исходники? Текущие правки останутся в отдельной резервной папке. Сначала закройте редактор."),
                    "Paneo", MessageBoxButton.YesNo, MessageBoxImage.Question, MessageBoxResult.No) == MessageBoxResult.Yes))
                { Preview(); OpenEditor(); }
                else Notify(L("No changes restored.", "Исходники не изменены."));
            });
            saveDraft.IsEnabled = restoreDraft.IsEnabled = false;
            refreshDraft = Preview;
            beginEditing = () =>
            {
                draft ??= new SceneDraft(Root, item);
                saveDraft.IsEnabled = restoreDraft.IsEnabled = true;
                Preview();
                scroll.ScrollToTop();
                OpenEditor();
            };
            Add(Card(parameters, Scale(L("Speed", "Скорость"), e.Speed, .25, 4, .05, v => e.Speed = v), Toggle(L("Send pointer position to the scene", "Передавать сцене позицию курсора"), e.Cursor, v => e.Cursor = v),
                Label(L("Saving in your editor updates only the preview. Save a working version to the library before applying it.",
                    "Сохранение в редакторе обновляет только предпросмотр. Перед применением сохраните рабочую версию в библиотеку.")),
                Wrap(Btn(L("Edit a copy", "Открыть копию в редакторе"), beginEditing), saveDraft, restoreDraft,
                    Btn(L("Copy agent instructions", "Скопировать задание агенту"), () =>
                    {
                        Clipboard.SetText(File.ReadAllText(Path.Combine(Assets, state.Russian ? "Agent.ru.md" : "Agent.en.md")));
                        Notify(L("Copied", "Скопировано"));
                    }))));
        }
        else
        {
            var fits = new[] { "cover", "contain", "stretch" };
            UIElement Time(string name, double seconds, Action<double> update)
            {
                var field = Entry(seconds.ToString(CultureInfo.CurrentCulture), 86);
                field.LostFocus += (_, __) =>
                {
                    if (double.TryParse(field.Text.Replace(',', '.'), NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out var result) &&
                        result >= 0 && result <= 604800) { seconds = result; update(result); }
                    field.Text = seconds.ToString(CultureInfo.CurrentCulture);
                };
                return Wrap(Label(name), field);
            }
            Add(Card(Label(L("Playback", "Воспроизведение"), 17, true),
                Wrap(Choice(new[] { L("Fill", "Заполнить"), L("Fit", "Вписать"), L("Stretch", "Растянуть") },
                    Array.IndexOf(fits, e.Fit), i => e.Fit = fits[i]),
                    Toggle(L("Loop", "Зациклить"), e.Loop, v => e.Loop = v)),
                Scale(L("Position X", "Позиция X"), e.AnchorX, 0, 1, .01, v => e.AnchorX = v),
                Scale(L("Position Y", "Позиция Y"), e.AnchorY, 0, 1, .01, v => e.AnchorY = v),
                Scale(L("Speed", "Скорость"), e.Speed, .25, 4, .05, v => e.Speed = v),
                Wrap(Time(L("From, s", "С, сек"), e.Start, v => e.Start = v),
                    Time(L("Until, s (0 = full)", "До, сек (0 = конец)"), e.End, v => e.End = v)),
                item.Type == "video" ? Scale(L("Volume", "Громкость"), e.Volume, 0, 1, .01, v => e.Volume = v) : null,
                item.Type == "video" ? Toggle(L("Mute behind full-screen apps", "Выключать звук за полноэкранными приложениями"), e.Duck, v => e.Duck = v) : null));
        }
        var fps = Scale(L("FPS limit", "Предел FPS"), e.Fps, 5, 60, 1, v => e.Fps = (int)v);
        fps.IsEnabled = !e.AutoFps;
        var scales = new[] { 1d, .75, .5, 0 };
        Add(Card(Label(L("Image and power", "Изображение и питание"), 17, true),
            item.Type != "scene" ? Scale(L("Brightness", "Яркость"), e.Brightness, 0, 2, .05, v => e.Brightness = v) : null,
            item.Type != "scene" ? Scale(L("Contrast", "Контраст"), e.Contrast, 0, 2, .05, v => e.Contrast = v) : null,
            item.Type != "scene" ? Scale(L("Saturation", "Насыщенность"), e.Saturation, 0, 2, .05, v => e.Saturation = v) : null,
            item.Type != "scene" ? Scale(L("Blur", "Размытие"), e.Blur, 0, 20, .5, v => e.Blur = v) : null,
            Toggle(L("Automatic FPS · up to 60 on AC, 15 on battery", "Авто FPS · до 60 от сети, 15 от батареи"),
                e.AutoFps, v => { e.AutoFps = v; fps.IsEnabled = !v; }),
            fps,
            Wrap(Label(L("Render resolution", "Разрешение отрисовки")),
                Choice(new[] { "100 %", "75 %", "50 %", L("Automatic", "Автоматически") },
                    Array.IndexOf(scales, e.ResolutionScale), i => e.ResolutionScale = scales[i])),
            Toggle(L("Pause on battery", "Пауза при питании от батареи"), e.PauseOnBattery, v => e.PauseOnBattery = v),
            Toggle(L("Pause for full-screen apps", "Пауза для полноэкранных приложений"), e.PauseFullscreen, v => e.PauseFullscreen = v),
            Wrap(Btn(L("Save", "Сохранить"), () => { Save(); Notify(L("Saved", "Сохранено")); }),
                Btn(L("Refresh preview", "Обновить просмотр"), () => { Preview(); scroll.ScrollToTop(); }),
                Btn(L("Reset", "Сбросить"), () =>
                {
                    item.Settings = item.Scene == null ? new Effects() : Media.FromScene(item.Path, item.Scene).Settings;
                    Save(); Navigate(current);
                }))));
    }

    void DisplaysPage()
    {
        var topology = Connected();
        topology.AnchorPlan(Draft);
        Add(Card(Label(L("Choose distinct monitors for each group. An empty selection uses all displays. Panorama spans one scene across the selected monitors.",
            "Для каждой группы выберите отдельные мониторы. Пустой список означает все экраны. Панорама растягивает одну сцену на выбранные экраны.")),
            Wrap(Btn(L("Apply groups", "Применить группы"), ApplyPlan, true),
                Btn(L("＋ Group", "＋ Группа"), () =>
                {
                    var g = new WallpaperGroup();
                    if (Selected != null) g.Playlist.Add(Selected.Id);
                    activeGroup = Draft.Groups.Count;
                    Draft.Groups.Add(g); Save(); Navigate(current);
                }),
                Btn(L("Last working version", "Рабочая версия"), () =>
                {
                    if (state.LastGood == null) { Notify(L("Nothing to restore", "Нет сохранённой версии")); return; }
                    state.Desktop = Files.Copy(state.LastGood);
                    foreach (var media in state.Library)
                        if (Draft.Styles.TryGetValue(media.Id, out var settings)) media.Settings = settings;
                    Save(); Play(Files.Copy(state.LastGood)); Navigate(current);
                }))));
        foreach (var g in Draft.Groups)
        {
            int index = Draft.Groups.IndexOf(g);
            var row = Col(Wrap(Label(L("Group ", "Группа ") + (index + 1), 17, true),
                Btn(index == activeGroup ? L("Selected", "Выбрана") : L("Select", "Выбрать"), () => { activeGroup = index; Navigate(current); }, index == activeGroup),
                Btn(L("Delete group", "Удалить группу"), () =>
                {
                    Draft.Groups.Remove(g); activeGroup = 0; Save(); Navigate(current);
                })));
            var modes = new[] { "duplicate", "single", "panorama" };
            row.Children.Add(Choice(new[] { L("Duplicate", "Дублировать"), L("One display", "Один монитор"), L("Panorama", "Панорама") },
                Array.IndexOf(modes, g.Mode), i => { g.Mode = modes[i]; Save(); }));
            foreach (var device in topology.Choices(g.Displays))
            {
                string title = DisplayText(topology, device);
                row.Children.Add(Toggle(title, g.Displays.Contains(device), v =>
                {
                    if (v) g.Displays.Add(device); else g.Displays.Remove(device);
                    Save();
                }));
            }

            row.Children.Add(Label(L("Playlist", "Плейлист"), 16, true));
            foreach (var id in g.Playlist)
            {
                var media = state.Library.FirstOrDefault(x => x.Id == id);
                if (media == null) continue;
                int position = g.Playlist.IndexOf(id);
                row.Children.Add(Wrap(Label((g.Selected == id ? "▶  " : "") + media.Title(state.Russian)),
                    Named(Btn("↑", () =>
                    {
                        if (position == 0) return;
                        g.Playlist.RemoveAt(position); g.Playlist.Insert(position - 1, id); Save(); Navigate(current);
                    }), L("Move up", "Поднять выше")),
                    Btn(L("Edit", "Изменить"), () => { selectedMedia = id; activeGroup = index; Navigate(editorIndex); }),
                    Named(Btn("×", () => { g.Playlist.Remove(id); g.Index = 0; Save(); Navigate(current); }), L("Remove from playlist", "Убрать из плейлиста"))));
            }
            var options = state.Library.Where(x => !g.Playlist.Contains(x.Id)).ToList();
            int choice = 0;
            if (options.Count != 0)
                row.Children.Add(Wrap(Choice(options.Select(x => x.Title(state.Russian)), 0, i => choice = i, 230),
                    Btn(L("＋ Add", "＋ Добавить"), () => { g.Playlist.Add(options[choice].Id); Save(); Navigate(current); })));
            var interval = Entry(g.Interval.ToString(), 80);
            interval.LostFocus += (_, __) =>
            {
                if (int.TryParse(interval.Text, out int seconds) && seconds >= 5 && seconds <= 86400) g.Interval = seconds;
                interval.Text = g.Interval.ToString();
            };
            row.Children.Add(Wrap(Label(L("Interval, s (5–86400)", "Интервал, сек (5–86400)")), interval,
                Toggle(L("Shuffle", "Случайно"), g.Shuffle, v => g.Shuffle = v),
                Btn(L("Next", "Далее"), () => { g.Next(random); Save(); ApplyPlan(); Navigate(current); })));
            row.Children.Add(Scale(L("Transition, s", "Переход, сек"), g.Fade, 0, 3, .1, v => g.Fade = v));
            Add(Card(row));
        }
    }
}
