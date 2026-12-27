import AppKit
import Combine

@MainActor
final class AppearanceProfiles: ObservableObject {
    static let shared = AppearanceProfiles()
    @Published private(set) var profiles: [AppearanceProfile]
    @Published private(set) var lastUsed: UUID?
    @Published var message = ""

    private let file = URL.applicationSupportDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Paneo")
        .appendingPathComponent("AppearanceProfiles.json")
    private let shortcuts = MASShortcutBindingStore()
    private var bound = Set<String>()
    private var subscriptions = Set<AnyCancellable>()
    private var started = false, recording = false, awake = true
    private var schedule = ProfileSchedule()
    private var screens = Set<String>()

    private init() {
        profiles = AppearanceProfile.Template.allCases.map { $0.makeProfile() }
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            let data = try ScenePackage.read(file, limit: 32 * 1024 * 1024)
            let saved = try JSONDecoder().decode([AppearanceProfile].self, from: data)
            guard saved.count <= 256, saved.allSatisfy(\.valid), Set(saved.map(\.id)).count == saved.count else {
                throw CocoaError(.coderReadCorrupt)
            }
            profiles = saved
        } catch { message = error.localizedDescription }
    }

    func start() {
        guard !started else { return }
        started = true
        screens = Set(WallpaperDisplay.connected().map(\.id))
        schedule = ProfileSchedule()
        _ = schedule.due(at: Date(), profiles: [])
        let center = NotificationCenter.default
        center.publisher(for: .shortcutRecording).sink { [weak self] notification in
            self?.recording = notification.object as? Bool == true
            self?.bind()
        }.store(in: &subscriptions)
        center.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(1300), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let connected = Set(WallpaperDisplay.connected().map(\.id))
                let added = connected.subtracting(self.screens)
                self.screens = connected
                if self.awake, let match = ProfileSchedule.connected(added, profiles: self.profiles) {
                    self.apply(match.id, automatic: true)
                }
            }.store(in: &subscriptions)
        let ws = NSWorkspace.shared.notificationCenter
        ws.publisher(for: NSWorkspace.sessionDidResignActiveNotification)
            .merge(with: ws.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification))
            .receive(on: RunLoop.main).sink { [weak self] notification in
                self?.awake = notification.name == NSWorkspace.sessionDidBecomeActiveNotification
                self?.bind()
            }.store(in: &subscriptions)
        Timer.publish(every: 15, tolerance: 2, on: .main, in: .common)
            .autoconnect().sink { [weak self] time in
                guard let self, self.awake, let match = self.schedule.due(at: time, profiles: self.profiles) else { return }
                self.apply(match.id, automatic: true)
            }.store(in: &subscriptions)
        shortcuts.configure()
        bind()
    }

    func stop() {
        started = false
        subscriptions.removeAll()
        bind()
    }

    private func bind() {
        let active = started && awake && !recording ? profiles : []
        let needed = Set(active.map(\.shortcutKey))
        for key in bound.subtracting(needed) {
            shortcuts.breakBinding(withDefaultsKey: key)
            bound.remove(key)
        }
        for profile in active where bound.insert(profile.shortcutKey).inserted {
            let id = profile.id
            shortcuts.bindShortcut(withDefaultsKey: profile.shortcutKey) { [weak self] in
                guard let self, self.started, self.awake, !self.recording else { return }
                self.apply(id)
            }
        }
    }

    @discardableResult
    private func save(_ values: [AppearanceProfile]) -> Bool {
        do {
            guard values.count <= 256, values.allSatisfy(\.valid) else { throw CocoaError(.coderInvalidValue) }
            let data = try JSONEncoder().encode(values)
            guard data.count <= 32 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            profiles = values
            bind()
            message = ""
            return true
        } catch { message = error.localizedDescription; return false }
    }

    func modify(_ profile: AppearanceProfile) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        var copy = profiles
        copy[index] = profile
        if !profile.automated || !profile.includeSystem { copy[index].allowAutomaticSystem = false }
        save(copy)
    }

    func remove(_ profile: AppearanceProfile) {
        guard profile.template == nil, save(profiles.filter { $0.id != profile.id }) else { return }
        UserDefaults.standard.removeObject(forKey: profile.shortcutKey)
        if lastUsed == profile.id { lastUsed = nil }
    }

    func capture(_ existing: AppearanceProfile? = nil, name: String = "") -> UUID? {
        var value = existing ?? AppearanceProfile(name: name)
        do {
            value.captured = try AppearanceProfile.snapshot(WallpaperCoordinator.shared.library)
            value.wallpaper = .snapshot
            value.system = DesktopSettingsStore.shared.snapshot()
            value.allowAutomaticSystem = false
            var copy = profiles
            if let index = copy.firstIndex(where: { $0.id == value.id }) { copy[index] = value }
            else { copy.append(value) }
            return save(copy) ? value.id : nil
        } catch { message = error.localizedDescription; return nil }
    }

    func reset(_ profile: AppearanceProfile) {
        guard var original = profile.template?.makeProfile() else { return }
        original.id = profile.id
        modify(original)
        UserDefaults.standard.removeObject(forKey: original.shortcutKey)
    }

    func export(_ profile: AppearanceProfile) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = profile.title + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try profile.exported().write(to: url, options: .atomic) }
        catch { message = error.localizedDescription }
    }

    func importProfile() -> UUID? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            let data = try ScenePackage.read(url, limit: 12 * 1024 * 1024)
            let value = try AppearanceProfile.imported(data, local: WallpaperCoordinator.shared.library)
            guard save(profiles + [value]) else { return nil }
            message = paneText("Imported. Review the system options and automation before enabling them.",
                               "Профиль добавлен. Проверьте параметры системы и автоматизацию перед включением.")
            return value.id
        } catch {
            message = paneText("Cannot import this profile. Check the file and local wallpapers.",
                               "Не удалось импортировать профиль. Проверьте файл и локальные обои.")
            return nil
        }
    }

    func apply(_ id: UUID, automatic: Bool = false) {
        guard let profile = profiles.first(where: { $0.id == id }), !automatic || profile.automated else { return }
        let wallpapers = WallpaperCoordinator.shared
        var notes = [String]()
        switch profile.wallpaper {
        case .unchanged: break
        case .pause: if !wallpapers.paused { wallpapers.togglePause() }
        case .snapshot:
            if let data = profile.captured { wallpapers.applyProfile(data) }
        default:
            if let data = wallpapers.exampleProfile(named: profile.wallpaper.rawValue) { wallpapers.applyProfile(data) }
            else { notes.append(paneText("Wallpaper unavailable.", "Обои недоступны.")) }
        }

        if let layout = profile.layoutID {
            if let found = WorkspaceStore.shared.archive.profiles.first(where: { $0.kind == .layout && $0.id == layout }),
               PaneCommands.shared.running, AXIsProcessTrusted(), !PaneoAccess.conflict(), !WorkspaceStore.shared.busy {
                WorkspaceStore.shared.runLayout(named: found.name)
            } else {
                notes.append(paneText("Layout skipped. Check window access and the saved layout.",
                                      "Раскладка пропущена. Проверьте доступ к окнам и сохранённую раскладку."))
            }
        }

        let system = profile.systemValues(automatic: automatic)
        if !system.isEmpty {
            let store = DesktopSettingsStore.shared
            if store.enabled, !store.trial { store.applyPreset(system) }
            else { notes.append(paneText("System settings skipped.", "Параметры системы пропущены.")) }
        }
        lastUsed = id
        message = notes.joined(separator: " ")
    }
}
