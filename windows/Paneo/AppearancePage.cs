using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using Paneo.Core;

namespace Paneo;

internal sealed partial class Shell
{
    readonly AppearanceSystem system = new AppearanceSystem();
    readonly string logPath = Path.Combine(Root, "appearance.json");
    ChangeLog log;
    DateTime deadline;
    int appearanceIndex;

    partial void PersonalizationPages()
    {
        appearanceIndex = pages.Count;
        pages.Add((L("Personalization", "Оформление"), "\uE771", AppearancePage));
    }

    void SaveLog() => Files.Save(logPath, log);
    partial void LoadPersonalization()
    {
        log = Files.Load<ChangeLog>(logPath);
        if (log.Testing) Restore(true);
        timer.Tick += (_, __) =>
        {
            if (!log.Testing || deadline == DateTime.MaxValue) return;
            int seconds = (int)Math.Ceiling((deadline - DateTime.UtcNow).TotalSeconds);
            if (seconds <= 0) Restore(true);
            else Notify(L("Keep the changes in Personalization within ", "Подтвердите изменения в «Оформлении» за ") + seconds + L(" s", " с"));
        };
    }

    partial void StopPersonalization()
    {
        if (log.Testing) Restore(true);
        // Temporary composition belongs to the current shell window only.
        if (log.Changes.Any(c => c.Key == "Tint"))
        {
            var tint = new ChangeLog { Changes = log.Changes.Where(c => c.Key == "Tint").ToList() };
            tint.Restore(system, false, () => { });
            if (tint.Changes.Count == 0) { log.Changes.RemoveAll(c => c.Key == "Tint"); SaveLog(); }
        }
    }

    void Restore(bool pending)
    {
        var problems = log.Restore(system, pending, SaveLog);
        Notify(problems.Count == 0 ? L("Changes reverted", "Изменения отменены") :
            L("Skipped: ", "Пропущено: ") + string.Join(", ", problems));
        if (log.Testing) deadline = DateTime.MaxValue;
        if (!exiting && current == appearanceIndex && pages.Count > 0) Navigate(current);
    }

    void TestAppearance(Dictionary<string, string> values)
    {
        if (log.Testing) return;
        try
        {
            foreach (var pair in values)
            {
                if (pair.Key != "AutoHide" && !state.ExperimentalAppearance) continue;
                log.Apply(system, pair.Key, pair.Value, SaveLog);
            }
            if (!log.Testing) return;
            deadline = DateTime.UtcNow.AddSeconds(15);
            Navigate(appearanceIndex);
            Reveal();
        }
        catch (Exception ex)
        {
            Restore(true);
            Notify(L("Not available: ", "Недоступно: ") + ex.Message);
        }
    }

    void AppearancePage()
    {
        bool eleven = AppearanceSystem.Eleven;
        if (log.Testing && deadline != DateTime.MaxValue)
            Add(Card(Label(L("Keep these changes?", "Сохранить изменения?"), 17, true),
                Label(L("The preview reverts in 15 seconds. Some changes appear only after you sign out.",
                    "Пробные настройки отменятся через 15 секунд. Часть изменений видна только после выхода из системы.")),
                Wrap(Btn(L("Keep", "Сохранить"), () => { log.Confirm(SaveLog); Notify(L("Saved", "Сохранено")); Navigate(current); }, true),
                    Btn(L("Revert", "Отменить"), () => Restore(true)))));
        Add(Card(Label(L("Windows appearance", "Оформление Windows"), 16, true),
            Label(L("Experimental controls write user settings. Availability depends on your Windows build. Paneo does not restart Explorer.",
                "Экспериментальные функции меняют параметры пользователя. Доступность зависит от сборки Windows. Paneo не перезапускает Проводник.")),
            Toggle(L("Enable experimental settings", "Включить экспериментальные настройки"), state.ExperimentalAppearance,
                v => { state.ExperimentalAppearance = v; Save(); Navigate(current); }),
            Btn(L("Restore all Paneo changes", "Вернуть исходные параметры"), () => Restore(false))));
        UIElement Setting(string key, string name, string[] options, string[] values = null)
        {
            values ??= options.Select((_, i) => i.ToString()).ToArray();
            try
            {
                string selected = system.Read(key);
                int initial = Array.IndexOf(values, selected);
                var title = Label(name); title.Width = 244;
                var field = Choice(new[] { L("System", "Системное") }.Concat(options), initial + 1, i =>
                {
                    if (i > 0) TestAppearance(new Dictionary<string, string> { [key] = values[i - 1] });
                    else if (initial >= 0) Navigate(current);
                });
                field.IsEnabled = !log.Testing && (key == "AutoHide" || state.ExperimentalAppearance);
                return Wrap(title, field);
            }
            catch (Exception) { return Label(name + L(" · unavailable", " · недоступно")); }
        }

        string[] offOn = { L("Off", "Выкл."), L("On", "Вкл.") };
        string[] darkLight = { L("Dark", "Тёмная"), L("Light", "Светлая") };
        var taskbar = Col(Label(L("Taskbar", "Панель задач"), 17, true),
            Setting("AutoHide", L("Auto-hide", "Автоскрытие"), offOn),
            eleven ? Setting("TaskbarAl", L("Alignment", "Выравнивание"), new[] { L("Left", "Слева"), L("Center", "По центру") })
                   : Setting("TaskbarSmallIcons", L("Small buttons", "Маленькие кнопки"), offOn),
            Setting("ShowTaskViewButton", L("Task view", "Просмотр задач"), offOn),
            eleven ? Setting("TaskbarDa", L("Widgets", "Виджеты"), offOn) : null,
            Setting("SearchboxTaskbarMode", L("Search", "Поиск"), new[] { L("Hidden", "Скрыт"), L("Icon", "Значок"), L("Box", "Поле") }));
        if (state.ExperimentalAppearance && !eleven)
        {
            try
            {
                taskbar.Children.Add(Setting("Tint", L("Temporary tint", "Временный оттенок"),
                    new[] { L("Transparent", "Прозрачный"), L("Blue", "Синий") },
                    new[] { AppearanceSystem.Tint("2:0:0:0"), AppearanceSystem.Tint("2:2:-2131790792:0") }));
            }
            catch (Exception) { }
        }
        Add(Card(taskbar), Card(Label(L("Colors", "Цвета"), 17, true),
            Setting("SystemUsesLightTheme", "Windows", darkLight),
            Setting("AppsUseLightTheme", L("Apps", "Приложения"), darkLight),
            Setting("EnableTransparency", L("Transparency", "Прозрачность"), offOn),
            Setting("ColorPrevalence", L("Accent on taskbar", "Акцент на панели задач"), offOn),
            Setting("AccentColor", L("Window accent", "Акцент окон"), new[] { L("Blue", "Синий"), L("Green", "Зелёный"), L("Violet", "Фиолетовый") },
                new[] { "-2598912", "-11568481", "-3321196" })),
            Card(Label(L("Desktop and Explorer", "Рабочий стол и Проводник"), 17, true),
                Setting("HideIcons", L("Hide desktop icons", "Скрыть значки"), offOn),
                Setting("IconSize", L("Icon size", "Размер значков"), new[] { "32", "48", "96" }, new[] { "32", "48", "96" }),
                Setting("HideFileExt", L("Show file extensions", "Показывать расширения"), offOn, new[] { "1", "0" }),
                Setting("Hidden", L("Show hidden files", "Скрытые файлы"), offOn, new[] { "2", "1" }),
                eleven ? Setting("UseCompactMode", L("Compact view", "Компактный вид"), offOn) : null),
            Wrap(Btn(L("Taskbar settings", "Панель задач"), () => Process.Start("ms-settings:taskbar")),
                Btn(L("Colors", "Цвета"), () => Process.Start("ms-settings:colors")),
                Btn(L("Snap", "Привязка окон"), () => Process.Start("ms-settings:multitasking")),
                Btn(L("Animations", "Анимации"), () => Process.Start(eleven ? "ms-settings:easeofaccess-visualeffects" : "ms-settings:easeofaccess-display"))));
    }
}
