import SwiftUI

@MainActor
struct WallpapersView: View {
    @ObservedObject private var service = WallpaperCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: UUID?
    @State private var query = ""
    @State private var favorites = false
    @State private var settings = WallpaperSettings()
    @State private var manifest: SceneManifest?
    @State private var screen = ""
    @State private var mode = WallpaperMode.mirror
    @State private var group = Set<String>()
    @State private var previewError = ""
    @State private var previewPaused = false
    @State private var revision = 0
    @State private var restoring: WallpaperItem?
    @State private var backup: URL?
    @State private var notice = ""
    @State private var playlist = WallpaperTarget(displays: [], playlist: [])

    private var item: WallpaperItem? {
        guard var item = service.library.items.first(where: { $0.id == selection }) else { return nil }
        item.settings = settings
        return item
    }

    private var screenIDs: [String] {
        if screen == "group" { return service.displays.map(\.id).filter(group.contains) }
        return screen.isEmpty ? service.displays.map(\.id) : [screen]
    }

    private var plan: WallpaperGeometry {
        let selected = screenIDs.compactMap { id in service.displays.first(where: { $0.id == id }) }
        return WallpaperGeometry(displays: selected, mode: selected.count > 1 ? mode : .individual)
    }

    private var canvas: CGSize {
        plan.displays.isEmpty ? CGSize(width: 800, height: 450) : plan.size
    }

    private var active: WallpaperTarget? {
        service.library.targets.first { Set($0.displays) == Set(screenIDs) }
    }

    private var results: [WallpaperItem] {
        service.library.items.filter {
            (!favorites || $0.favorite) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                || $0.kind.title.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            destinations
            Divider()
            GeometryReader { area in
                HStack(spacing: 0) {
                    collection.frame(width: min(240, max(174, area.size.width * 0.31)))
                    Divider()
                    if let item { inspector(item, previewHeight: min(208, max(108, area.size.height * 0.34))) }
                    else {
                        ContentUnavailableView {
                            Label(paneText("Wallpapers", "Обои"), systemImage: "photo.on.rectangle")
                        } description: {
                            Text(paneText("Add a movie, GIF or scene.", "Добавьте видео, GIF или сцену."))
                        } actions: {
                            Button(paneText("Add…", "Добавить…")) { add(WallpaperFiles.choose()) }
                        }
                    }
                }
            }
            Divider()
            actions
        }
        .alert(paneText("Restore the last working version?", "Вернуть рабочую версию?"),
               isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
               presenting: restoring) { source in
            Button(paneText("Restore", "Восстановить"), role: .destructive) { restore(source) }
            Button(paneText("Cancel", "Отмена"), role: .cancel) {}
        } message: { source in
            Text(paneText("The script, manifest and poster will be replaced. A backup will be kept.",
                          "Скрипт, манифест и постер будут заменены. Сохраним резервную копию.") + "\n" + source.url.path)
        }
        .dropDestination(for: URL.self) { urls, _ in add(urls); return !urls.isEmpty }
        .onAppear {
            previewPaused = reduceMotion
            if service.displays.count > 1 {
                group = Set(service.displays.map(\.id))
                if let target = service.library.targets.first(where: { $0.displays.count > 1 }) {
                    group = Set(target.displays)
                    screen = group == Set(service.displays.map(\.id)) ? "" : "group"
                } else { screen = service.displays.first?.id ?? "" }
            }
            selectCurrent()
        }
        .onChange(of: selection) { _, _ in loadSelection() }
        .onChange(of: screen) { _, _ in selectCurrent() }
        .onChange(of: reduceMotion) { _, enabled in if enabled { previewPaused = true } }
        .onChange(of: service.displays) { _, values in
            if screen != "group", !values.contains(where: { $0.id == screen }) { screen = "" }
            if group.isEmpty { group = Set(values.map(\.id)) }
        }
        .onChange(of: service.library.items.map(\.id)) { _, ids in
            if !ids.contains(where: { $0 == selection }) { selection = ids.first }
        }
    }

    private var destinations: some View {
        HStack(spacing: 12) {
            Image(systemName: "display").foregroundStyle(.secondary)
            Picker(paneText("Display", "Дисплей"), selection: $screen) {
                Text(paneText("All displays", "Все дисплеи")).tag("")
                if service.displays.count > 2 || screen == "group" {
                    Text(paneText("Display group", "Группа дисплеев")).tag("group")
                }
                ForEach(service.displays) { display in Text(display.name).tag(display.id) }
            }
            .labelsHidden().frame(maxWidth: 210)
            Spacer()
            if screen == "group" {
                Menu(paneText("Choose", "Выбрать")) {
                    ForEach(service.displays) { display in
                        Toggle(display.name, isOn: Binding(get: { group.contains(display.id) }, set: { enabled in
                            if enabled { group.insert(display.id) } else { group.remove(display.id) }
                        }))
                    }
                }.fixedSize()
            }
            if !service.library.targets.isEmpty {
                Button {
                    service.togglePause()
                } label: {
                    Label(service.paused ? paneText("Resume all", "Продолжить") : paneText("Pause all", "Приостановить"),
                          systemImage: service.paused ? "play.fill" : "pause.fill")
                }
                Menu {
                    Button(paneText("Restore original background", "Вернуть прежний фон")) { service.clear(displays: screenIDs) }
                    Button(paneText("Restore on all displays", "Вернуть на всех дисплеях")) { service.clearAll() }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(paneText("Restore desktop", "Восстановить рабочий стол"))
            }
        }.padding(.horizontal, 16).padding(.vertical, 11)
    }

    private var collection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                TextField(paneText("Find wallpaper", "Поиск обоев"), text: $query)
                Button { favorites.toggle() } label: {
                    Image(systemName: favorites ? "star.fill" : "star")
                }.help(paneText("Show favorites", "Только избранные"))
                Menu {
                    Button(paneText("Add files or scene…", "Добавить файлы или сцену…")) { add(WallpaperFiles.choose()) }
                    Button(paneText("New scene from template…", "Новая сцена из шаблона…")) {
                        duplicate(WallpaperItem.resources.appendingPathComponent("Template"))
                    }
                    Button(paneText("Copy instructions for agent", "Скопировать задание агенту")) {
                        perform {
                            try WallpaperFiles.copyInstructions()
                            notice = paneText("Instructions copied", "Задание скопировано")
                        }
                    }
                } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(paneText("Add wallpaper", "Добавить обои"))
            }.padding(10)
            List(results, selection: $selection) { source in
                HStack(spacing: 8) {
                    WallpaperPoster(item: source)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(source.title).lineLimit(2).help(source.title)
                        HStack(spacing: 4) {
                            if source.favorite { Image(systemName: "star.fill") }
                            Text(source.kind.title)
                            if service.current.values.contains(source.id) {
                                Image(systemName: "checkmark.circle.fill").accessibilityLabel(paneText("Applied", "Применено"))
                            }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4)
                 .tag(source.id)
                 .contextMenu { itemMenu(source) }
            }
            .listStyle(.inset)
            .overlay {
                if results.isEmpty { Text(paneText("No matches", "Ничего не найдено")).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private func itemMenu(_ item: WallpaperItem) -> some View {
        Button(item.favorite ? paneText("Remove from favorites", "Убрать из избранного") : paneText("Favorite", "В избранное")) {
            service.toggleFavorite(item.id)
        }
        if item.kind == .scene {
            Button(paneText("Make editable copy…", "Создать копию для редактирования…")) { duplicate(item.url) }
            if !item.example {
                Button(paneText("Edit script", "Открыть скрипт в редакторе")) { perform { try WallpaperFiles.edit(item) } }
                Button(paneText("Edit manifest", "Открыть манифест")) { perform { try WallpaperFiles.edit(item, file: "manifest.json") } }
                Button(paneText("Restore working version…", "Вернуть рабочую версию…")) { restoring = item }
            }
        }
        Button(paneText("Show in Finder", "Показать в Finder")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        if !item.example {
            Button(paneText("Remove from library", "Убрать из библиотеки"), role: .destructive) { service.remove(item.id) }
                .disabled(service.library.targets.contains(where: { $0.playlist.contains(item.id) }))
        }
    }

    private func inspector(_ item: WallpaperItem, previewHeight: CGFloat) -> some View {
        Form {
            Section {
                if screenIDs.count > 1 {
                    Picker(paneText("Across displays", "На дисплеях"), selection: $mode) {
                        Text(paneText("Duplicate", "Дублировать")).tag(WallpaperMode.mirror)
                        Text(paneText("Panorama", "Панорама")).tag(WallpaperMode.panorama)
                    }.pickerStyle(.segmented).labelsHidden()
                }
                WallpaperPreview(item: item, canvas: canvas, revision: revision, paused: previewPaused, reloaded: {
                    guard selection == item.id else { return }
                    notice = paneText("Preview reloaded. Apply to update the desktop.", "Просмотр обновлён. Нажмите «Применить», чтобы изменить фон.")
                    reload()
                }) { previewError = $0 }
                    .aspectRatio(canvas.width / canvas.height, contentMode: .fit).frame(maxHeight: previewHeight)
                    .overlay { if plan.mode == .panorama { PanoramaOverlay(plan: plan) } }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel(paneText("Wallpaper preview", "Предпросмотр обоев"))
                    .frame(maxWidth: .infinity)
                HStack {
                    Text(item.title).font(.headline).lineLimit(2)
                    Spacer()
                    Button { previewPaused.toggle() } label: {
                        Image(systemName: previewPaused ? "play.fill" : "pause.fill")
                    }.help(paneText("Play or pause preview", "Запустить или остановить просмотр"))
                    Button { reload() } label: { Image(systemName: "arrow.clockwise") }
                        .help(paneText("Reload from disk", "Перезагрузить с диска"))
                    Menu { itemMenu(item) } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(paneText("Wallpaper options", "Действия с обоями"))
                }
                if !previewError.isEmpty {
                    Label(previewError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(paneText("Reload", "Перезагрузить")) { reload() }
                        if item.kind == .scene && !item.example {
                            Button(paneText("Restore code…", "Вернуть код…")) { restoring = item }
                        } else {
                            Button(paneText("Undo adjustments", "Отменить изменения")) { loadSelection() }
                        }
                    }
                }
            }
            if let manifest, item.kind == .scene {
                SceneControls(manifest: manifest, settings: $settings)
            }
            WallpaperControls(kind: item.kind, settings: $settings, policy: Binding(get: { service.library.policy }, set: { service.setPolicy($0) }))
            PlaylistControls(target: $playlist, items: service.library.items, first: item.id)
        }
        .formStyle(.grouped)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if !service.error.isEmpty || !notice.isEmpty {
                Text(service.error.isEmpty ? notice : service.error).font(.callout).lineLimit(3).textSelection(.enabled)
                if let backup {
                    Button(paneText("Show backup", "Показать копию")) { NSWorkspace.shared.open(backup) }
                }
                Button { service.error = ""; notice = ""; backup = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).help(paneText("Dismiss", "Закрыть"))
            } else if let target = active, let id = service.current[target.id],
                      let source = service.library.items.first(where: { $0.id == id }) {
                let state = service.paused ? paneText("Paused", "Пауза") : service.reasons[target.id] ?? paneText("Applied", "Установлено")
                Text(state + " · " + source.title).foregroundStyle(.secondary).lineLimit(2)
                if target.playlist.count > 1 {
                    Button { service.next(target) } label: { Image(systemName: "forward.end.fill") }
                        .help(paneText("Next wallpaper", "Следующие обои"))
                }
            } else {
                Text(paneText("Preview only", "Предпросмотр")).foregroundStyle(.secondary)
            }
            Spacer()
            if service.applying { ProgressView().controlSize(.small) }
            Button(paneText("Apply", "Применить")) {
                guard let item else { return }
                var target = playlist
                target.id = UUID()
                target.displays = screenIDs
                target.mode = plan.mode
                target.playlist = [item.id] + playlist.playlist.filter { $0 != item.id }
                service.apply(item: item, target: target)
                notice = ""
            }
            .buttonStyle(.borderedProminent)
            .disabled(service.applying || item == nil || !previewError.isEmpty || screenIDs.isEmpty || !settings.valid)
        }.padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func selectCurrent() {
        if let target = active {
            mode = target.mode == .panorama ? .panorama : .mirror
            selection = target.playlist.first
        } else if selection == nil { selection = service.library.items.first?.id }
        loadSelection()
    }

    private func loadSelection() {
        guard let source = service.library.items.first(where: { $0.id == selection }) else { return }
        settings = source.settings
        if let active, active.playlist.first == selection { playlist = active }
        else { playlist = WallpaperTarget(displays: [], playlist: []) }
        playlist.playlist.removeAll(where: { $0 == selection })
        previewError = ""
        reload()
    }

    private func reload() {
        manifest = nil
        if let item, item.kind == .scene { manifest = try? ScenePackage(item.url).manifest }
        revision += 1
    }

    private func restore(_ source: WallpaperItem) {
        Task {
            do {
                backup = try await SceneHistory.shared.restore(source)
                notice = paneText("Working version restored.", "Рабочая версия восстановлена.")
                if selection == source.id { reload() }
            } catch { service.error = error.localizedDescription }
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { service.error = error.localizedDescription }
    }

    private func duplicate(_ url: URL) {
        perform {
            guard let copy = try WallpaperFiles.copyScene(from: url) else { return }
            query = ""; favorites = false
            selection = try service.add([copy])
            try WallpaperFiles.edit(copy)
        }
    }

    private func add(_ urls: [URL]) {
        Task {
            for url in urls {
                do {
                    let source = try await Task.detached { try WallpaperFiles.sources(url) }.value
                    query = ""; favorites = false
                    selection = try service.add(source)
                } catch { service.error = url.lastPathComponent + ": " + error.localizedDescription }
            }
        }
    }
}

private struct PlaylistControls: View {
    @Binding var target: WallpaperTarget
    let items: [WallpaperItem]
    let first: UUID

    var body: some View {
        Section {
            DisclosureGroup(paneText("Playlist", "Плейлист")) {
                ForEach(target.playlist, id: \.self) { id in
                    if let item = items.first(where: { $0.id == id }) {
                        HStack {
                            Text(item.title).lineLimit(2)
                            Spacer()
                            Button {
                                if let index = target.playlist.firstIndex(of: id), index > 0 {
                                    target.playlist.swapAt(index, index - 1)
                                }
                            } label: { Image(systemName: "arrow.up") }
                                .disabled(target.playlist.first == id).help(paneText("Move up", "Поднять"))
                            Button { target.playlist.removeAll(where: { $0 == id }) } label: { Image(systemName: "minus.circle") }
                                .help(paneText("Remove from playlist", "Убрать из плейлиста"))
                        }
                    }
                }
                Menu(paneText("Add after selected wallpaper", "Добавить после выбранных обоев")) {
                    ForEach(items.filter { $0.id != first && !target.playlist.contains($0.id) }) { item in
                        Button(item.title) { target.playlist.append(item.id) }
                    }
                }
                if !target.playlist.isEmpty {
                    Toggle(paneText("Shuffle", "В случайном порядке"), isOn: $target.shuffle)
                    TextField(paneText("Interval, seconds (5–86400)", "Интервал, с (5–86400)"), value: $target.interval, format: .number)
                    WallpaperAdjustment(paneText("Fade, seconds", "Переход, с"), $target.transition, 0...4, 0.1)
                }
            }
        }
    }
}
/// Preview the exact monitor crops, including unused gaps in the display layout.
private struct PanoramaOverlay: View {
    let plan: WallpaperGeometry

    var body: some View {
        Canvas { context, size in
            var gaps = Path(CGRect(origin: .zero, size: size))
            let sx = size.width / plan.size.width, sy = size.height / plan.size.height
            for display in plan.displays {
                let viewport = plan.viewport(for: display)
                let rect = CGRect(x: viewport.minX * sx, y: (plan.size.height - viewport.maxY) * sy,
                                  width: viewport.width * sx, height: viewport.height * sy)
                gaps.addRect(rect)
                context.stroke(Path(rect), with: .color(.white.opacity(0.65)), lineWidth: 1)
            }
            context.fill(gaps, with: .color(.black.opacity(0.75)), style: FillStyle(eoFill: true))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
