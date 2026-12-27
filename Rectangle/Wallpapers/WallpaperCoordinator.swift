import AppKit
import Combine

@MainActor
final class WallpaperCoordinator: ObservableObject {
    static let shared = WallpaperCoordinator()
    private static let key = "Paneo.wallpapers.v1"
    @Published private(set) var library = WallpaperLibrary()
    @Published private(set) var paused = false
    @Published private(set) var displays = [WallpaperDisplay]()
    @Published private(set) var current = [UUID: UUID]()
    @Published private(set) var reasons = [UUID: String]()
    @Published private(set) var applying = false
    @Published var error = ""

    private struct Playback {
        let player: WallpaperPlayer
        let target: WallpaperTarget
        let displays: [WallpaperDisplay]
        var nextChange: Double
    }

    private var running = [UUID: Playback]()
    private var loading = [UUID: WallpaperPlayer]()
    private var windows = [String: WallpaperWindow]()
    private var subscriptions = Set<AnyCancellable>()
    private var environment = WallpaperEnvironment()
    private var sleepReasons = Set<String>()
    private var started = false, demo = false
    private var applyingID: UUID?
    private var policyTimer: Timer?

    private init() {
        displays = WallpaperDisplay.connected()
        if let stored = UserDefaults.standard.data(forKey: Self.key) {
            do { library = try WallpaperLibrary.decode(stored) }
            catch { self.error = error.localizedDescription }
        }
        library.addExamples()
        paused = library.paused
    }

    func start() {
        guard !started else { return }
        started = true
        displays = WallpaperDisplay.connected()
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.displays = WallpaperDisplay.connected()
                self.reconcile()
            }.store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, key: "sleep")
        observe(workspace, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, key: "screens")
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, key: "session")
        observe(DistributedNotificationCenter.default(), .init("com.apple.screenIsLocked"),
                .init("com.apple.screenIsUnlocked"), key: "lock")
        reconcile()
    }

    private func observe(_ center: NotificationCenter, _ off: Notification.Name, _ on: Notification.Name, key: String) {
        center.publisher(for: off).merge(with: center.publisher(for: on))
            .receive(on: RunLoop.main).sink { [weak self] note in
                guard let self else { return }
                if note.name == off { self.sleepReasons.insert(key) } else { self.sleepReasons.remove(key) }
                self.environment.sleeping = !self.sleepReasons.isEmpty
                self.refreshPolicy()
            }.store(in: &subscriptions)
    }

    func stop() {
        started = false
        subscriptions.removeAll()
        policyTimer?.invalidate()
        policyTimer = nil
        sleepReasons.removeAll()
        environment = WallpaperEnvironment()
        cancelLoads()
        for playback in running.values { playback.player.stop() }
        running.removeAll()
        current.removeAll()
        reasons.removeAll()
        for window in windows.values { window.close() }
        windows.removeAll()
    }

    #if DEBUG
    func previewExample(onDesktop url: URL) {
        do {
            let item = try WallpaperItem.load(url)
            stop()
            error = ""
            demo = true
            let target = WallpaperTarget(displays: WallpaperDisplay.connected().map(\.id), mode: .mirror, playlist: [item.id])
            library = WallpaperLibrary(items: [item], targets: [target], policy: WallpaperPolicy(pauseFullscreen: false, pauseLowPower: false))
            paused = false
            start()
        } catch { self.error = error.localizedDescription }
    }

    #endif

    func profileData() -> Data { (try? JSONEncoder().encode(library)) ?? Data() }

    func exampleProfile(named name: String) -> Data? {
        guard let item = library.items.first(where: { $0.example && $0.path == name }),
              !displays.isEmpty else { return nil }
        var preset = library
        preset.targets = [WallpaperTarget(displays: displays.map(\.id), mode: .mirror, playlist: [item.id])]
        preset.paused = false
        return try? JSONEncoder().encode(preset)
    }

    func applyProfile(_ data: Data) {
        do {
            var profile = try WallpaperLibrary.decode(data)
            for item in library.items where !profile.items.contains(where: { $0.id == item.id || $0.url == item.url }) {
                profile.items.append(item)
            }
            profile.addExamples()
            guard profile.valid else { throw WallpaperError.invalidSettings }
            library = profile
            paused = profile.paused
            save()
            reconcile(force: true)
        } catch { self.error = error.localizedDescription }
    }

    func togglePause() {
        paused.toggle()
        library.paused = paused
        save()
        refreshPolicy()
    }

    func clearAll() {
        library.targets.removeAll()
        paused = false
        library.paused = false
        error = ""
        save()
        reconcile()
    }

    func clear(displays: [String]) {
        library.clear(displays: displays)
        save()
        reconcile()
    }

    func setPolicy(_ policy: WallpaperPolicy) {
        library.policy = policy
        save()
        refreshPolicy()
    }

    func toggleFavorite(_ id: UUID) {
        guard let index = library.items.firstIndex(where: { $0.id == id }) else { return }
        library.items[index].favorite.toggle()
        save()
    }

    func remove(_ id: UUID) {
        guard !library.targets.contains(where: { $0.playlist.contains(id) }) else { return }
        library.items.removeAll(where: { $0.id == id && !$0.example })
        Task { await SceneHistory.shared.forget(id) }
        save()
    }

    func add(_ items: [WallpaperItem]) throws -> UUID? {
        var next = library
        var known = Set(next.items.map(\.url))
        for item in items where known.insert(item.url).inserted { next.items.append(item) }
        guard next.valid, try JSONEncoder().encode(next).count <= 8 * 1024 * 1024 else {
            throw WallpaperError.invalidSettings
        }
        library = next
        save()
        return next.items.first { $0.url == items.first?.url }?.id
    }

    func apply(item: WallpaperItem, target: WallpaperTarget) {
        var next = library
        guard let index = next.items.firstIndex(where: { $0.id == item.id }) else { return }
        next.items[index] = item
        next.assign(target)
        guard next.valid, let first = target.playlist.first, let selected = next.items.first(where: { $0.id == first })
        else { error = WallpaperError.invalidSettings.localizedDescription; return }
        let screens = connected(target)
        guard !screens.isEmpty else { error = WallpaperError.missingDisplay.localizedDescription; return }
        if let old = applyingID { loading.removeValue(forKey: old)?.stop() }
        applyingID = target.id
        applying = true
        error = ""
        // Commit only after the new source has produced a valid frame.
        prepare(selected, target, screens: screens, edit: item)
    }

    func next(_ target: WallpaperTarget) {
        guard loading[target.id] == nil,
              let previous = current[target.id] ?? target.playlist.first,
              let id = target.next(after: previous), let item = library.items.first(where: { $0.id == id })
        else { return }
        let screens = connected(target)
        guard !screens.isEmpty else { return }
        if let elapsed = running[target.id]?.player.elapsed { running[target.id]?.nextChange = elapsed + target.interval }
        prepare(item, target, screens: screens)
    }

    private func connected(_ target: WallpaperTarget) -> [WallpaperDisplay] {
        target.displays.compactMap { id in displays.first(where: { $0.id == id }) }
    }

    private func save() {
        guard !demo, library.valid else { return }
        UserDefaults.standard.set(profileData(), forKey: Self.key)
    }

    private func cancelLoads() {
        for player in loading.values { player.stop() }
        loading.removeAll()
        applyingID = nil
        applying = false
    }

    private func reconcile(force: Bool = false) {
        guard started else { return }
        cancelLoads()
        var visible = Set<String>()
        var retained = Set<UUID>()
        for target in library.targets {
            let screens = connected(target)
            guard !screens.isEmpty else { continue }
            visible.formUnion(screens.map(\.id))
            let old = running[target.id]
            let activeID = force ? target.playlist.first : old?.player.item.id ?? target.playlist.first
            guard let item = library.items.first(where: { $0.id == activeID }) else { continue }
            retained.insert(target.id)
            if !force, let old, old.target == target, old.displays == screens, old.player.item.settings == item.settings { continue }
            prepare(item, target, screens: screens)
        }
        for id in running.keys where !retained.contains(id) {
            running.removeValue(forKey: id)?.player.stop()
            current[id] = nil
        }
        for key in windows.keys where !visible.contains(key) || !displays.contains(where: { $0 == windows[key]?.display }) {
            windows.removeValue(forKey: key)?.close()
        }
        if retained.isEmpty {
            policyTimer?.invalidate()
            policyTimer = nil
        } else if policyTimer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshPolicy() }
            }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            policyTimer = timer
        }
        refreshPolicy()
    }

    private func prepare(_ item: WallpaperItem, _ target: WallpaperTarget, screens: [WallpaperDisplay], edit: WallpaperItem? = nil) {
        let geometry = WallpaperGeometry(displays: screens, mode: target.mode)
        let player = WallpaperPlayer(item: item, size: geometry.size, scale: geometry.scale)
        loading[target.id]?.stop()
        loading[target.id] = player
        player.setPaused(true, muted: true)
        player.cursor = { geometry.cursor(NSEvent.mouseLocation, fit: item.settings.fit) }
        player.onError = { [weak self, weak player] failure in
            guard let self else { return }
            if self.loading[target.id] === player { self.loading[target.id] = nil }
            if self.applyingID == target.id { self.applyingID = nil; self.applying = false }
            self.error = item.title + ": " + failure.localizedDescription
        }
        player.onFrame = { [weak self, weak player] image in
            guard let self, let player else { return }
            let first = self.loading[target.id] === player
            if first {
                self.loading[target.id] = nil
                self.running[target.id]?.player.stop()
                self.running[target.id] = Playback(player: player, target: target, displays: screens, nextChange: target.interval)
                self.current[target.id] = item.id
                if let edit {
                    if let index = self.library.items.firstIndex(where: { $0.id == edit.id }) {
                        self.library.items[index].settings = edit.settings
                    }
                    self.library.assign(target)
                    self.save()
                    self.reconcile()
                } else {
                    self.refreshPolicy()
                }
            }
            guard self.running[target.id]?.player === player else { return }
            for display in screens {
                guard self.library.targets.first(where: { $0.displays.contains(display.id) })?.id == target.id else { continue }
                if self.windows[display.id] == nil {
                    let window = WallpaperWindow(display: display)
                    self.windows[display.id] = window
                    window.orderFrontRegardless()
                }
                if first { self.windows[display.id]?.surface.configure(geometry, display: display) }
                self.windows[display.id]?.surface.show(image, settings: item.settings, fade: first ? target.transition : 0)
            }
        }
        player.start()
    }

    private func refreshPolicy() {
        guard !running.isEmpty else { reasons = [:]; return }
        let checkAudio = running.values.contains { $0.player.item.settings.volume > 0 && $0.player.item.settings.duckAudio }
        environment.update(policy: library.policy, displays: displays, checkAudio: checkAudio)
        var updated = [UUID: String]()
        for (id, playback) in running {
            let player = playback.player
            let reason = environment.pauseReason(library.policy, displays: playback.displays)
            let suspended = paused || reason != nil
            player.setPaused(suspended, muted: environment.otherAudio && player.item.settings.duckAudio)
            if let reason { updated[id] = reason }
            else if player.finished { updated[id] = paneText("Finished", "Завершено") }
            if !suspended && (player.elapsed >= playback.nextChange || player.finished) && playback.target.playlist.count > 1 {
                next(playback.target)
            }
        }
        if reasons != updated { reasons = updated }
    }
}
