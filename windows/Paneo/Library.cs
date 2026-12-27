using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;
using Paneo.Core;
using Forms = System.Windows.Forms;

namespace Paneo;

internal sealed partial class Shell
{
    static readonly string[] VideoFormats = { ".mp4", ".m4v", ".wmv", ".webm", ".mov", ".avi", ".mkv" };

    Media Import(string source)
    {
        string path = Path.GetFullPath(source);
        if (new Uri(path).IsUnc) throw new InvalidDataException(path);
        string extension = Path.GetExtension(path).ToLowerInvariant();
        Media item;
        if (Directory.Exists(path) || extension == ".zip" || extension == ".paneowallpaper" ||
            Path.GetFileName(path) == "manifest.json" || Path.GetFileName(path) == "scene.js")
        {
            if (Path.GetFileName(path) == "manifest.json" || Path.GetFileName(path) == "scene.js") path = Path.GetDirectoryName(path);
            var package = ScenePackage.Open(path);
            item = Media.FromScene(package.Install(ScenesFolder), package.Manifest);
        }
        else
        {
            if (!File.Exists(path) || (extension != ".gif" && !VideoFormats.Contains(extension))) throw new InvalidDataException(path);
            var existing = state.Library.FirstOrDefault(x => x.Path.Equals(path, StringComparison.OrdinalIgnoreCase));
            if (existing != null) return existing;
            item = new Media { Path = path, Type = extension == ".gif" ? "gif" : "video", Name = Path.GetFileNameWithoutExtension(path) };
        }
        state.Library.Add(item);
        return item;
    }

    void ImportAll(string[] sources)
    {
        int added = 0; string error = "";
        foreach (var source in sources)
        {
            try
            {
                if (Directory.Exists(source) && !File.Exists(Path.Combine(source, "manifest.json")))
                {
                    foreach (var f in Directory.EnumerateFiles(source).Where(x => VideoFormats.Contains(Path.GetExtension(x).ToLowerInvariant()) ||
                        Path.GetExtension(x).Equals(".gif", StringComparison.OrdinalIgnoreCase)).Take(500))
                    {
                        selectedMedia = Import(f).Id;
                        added++;
                    }
                }
                else { selectedMedia = Import(source).Id; added++; }
            }
            catch (Exception ex) { error = L("Import failed: ", "Ошибка импорта: ") + ex.Message; }
        }
        Save();
        Navigate(libraryIndex);
        Notify(error.Length > 0 ? error : L("Added: ", "Добавлено: ") + added);
    }

    void LibraryPage()
    {
        bool onlyFavorites = false;
        int kind = 0;
        var query = Entry("", 210);
        var collection = Wrap();
        var summary = Label("");
        var import = Btn(L("＋ Add files", "＋ Добавить файлы"), () =>
        {
            var dialog = new OpenFileDialog { Multiselect = true, Filter =
                L("Wallpapers", "Обои") + "|*.mp4;*.wmv;*.m4v;*.webm;*.mov;*.avi;*.mkv;*.gif;*.paneowallpaper;*.zip;manifest.json;scene.js" };
            if (dialog.ShowDialog(this) == true) ImportAll(dialog.FileNames);
        }, true);
        var folder = Btn(L("Add folder", "Папка"), () =>
        {
            using var dialog = new Forms.FolderBrowserDialog { ShowNewFolderButton = false };
            if (dialog.ShowDialog() == Forms.DialogResult.OK) ImportAll(new[] { dialog.SelectedPath });
        });
        var filter = Choice(new[] { L("All types", "Все типы"), L("Video", "Видео"), "GIF", "JavaScript" },
            0, i => { kind = i; Populate(); }, 144);
        Add(Card(Label(L("Drop a local video, GIF, scene folder or .paneowallpaper archive here. Video formats depend on installed Windows codecs.",
            "Перетащите сюда видео, GIF, папку сцены или архив .paneowallpaper. Форматы видео зависят от кодеков Windows.")),
            Wrap(import, folder, Btn(state.Paused ? L("Resume", "Продолжить") : L("Pause", "Пауза"), PauseDesktop),
                Btn(L("Restore Windows background", "Вернуть фон Windows"), StopWallpaper)),
            Wrap(Label(L("Search", "Поиск")), query, filter, Toggle(L("★ Favorites", "★ Избранное"), false, v => { onlyFavorites = v; Populate(); }))),
            summary, collection);
        query.TextChanged += (_, __) => Populate();

        void Populate()
        {
            collection.Children.Clear();
            foreach (var item in state.Library.Where(item =>
                (!onlyFavorites || item.Favorite) && (kind == 0 || item.Type == new[] { "", "video", "gif", "scene" }[kind]) &&
                (item.Name + " " + item.Title(true)).IndexOf(query.Text.Trim(), StringComparison.OrdinalIgnoreCase) >= 0))
            {
                var image = new Image { Width = 176, Height = 96, Stretch = Stretch.UniformToFill };
                image.Loaded += async (_, __) =>
                {
                    if (image.Source == null && image.IsLoaded) image.Source = await Task.Run(() => Thumbnails.Get(item));
                };
                var tile = Btn("", () => { selectedMedia = item.Id; Navigate(editorIndex); });
                var title = Label(item.Title(state.Russian), 14, true);
                title.TextTrimming = TextTrimming.CharacterEllipsis;
                title.TextWrapping = TextWrapping.NoWrap; title.MaxWidth = 176;
                Named(tile, item.Title(state.Russian));
                tile.Content = Col(new Border { Background = Solid("#DBE6F6"), Child = image }, title,
                    Label((item.Favorite ? "★   " : "") + (item.Type == "scene" ? "JavaScript" : item.Type == "gif" ? "GIF" : L("Video", "Видео")), 12));
                tile.Background = Brushes.White; tile.Margin = new Thickness(0, 0, 10, 10); tile.ToolTip = item.Path;
                collection.Children.Add(tile);
            }
            summary.Text = collection.Children.Count > 0 ? L("Wallpapers: ", "Обои: ") + collection.Children.Count :
                L("No matches. Add files or change the search.", "Ничего не найдено. Добавьте файлы или измените поиск.");
        }
        Populate();
    }

    void EditSource(Media item)
    {
        // Work on a copy: the running scene remains intact until a fresh import succeeds.
        var target = Path.Combine(Root, "Edits", item.Id);
        if (!Directory.Exists(target))
        {
            Directory.CreateDirectory(target);
            foreach (var file in new[] { "scene.js", "manifest.json", "preview.png" })
                File.Copy(Path.Combine(Path.GetDirectoryName(item.Path), file), Path.Combine(target, file));
        }
        Process.Start("notepad.exe", "\"" + Path.Combine(target, "scene.js") + "\"");
        Process.Start("explorer.exe", "\"" + target + "\"");
        Notify(L("Import the edited folder as a new version.", "Импортируйте изменённую папку как новую версию."));
    }

    void RemoveMedia(Media item)
    {
        bool Used(DesktopPlan plan) => plan != null && plan.Groups.Any(g => g.Playlist.Contains(item.Id));
        if (Used(Draft) || Used(state.LastGood) || Used(playing) || state.Profiles.Any(p => Used(p.Plan)))
        {
            Notify(L("First remove this item from displays, active wallpaper and profiles.", "Сначала уберите обои из групп мониторов, активного фона и профилей."));
            return;
        }
        if (Used(state.Previous)) state.Previous = null;
        state.Library.Remove(item); selectedMedia = state.Library.FirstOrDefault()?.Id;
        Save(); Navigate(libraryIndex);
    }
}
