import AppKit
import Combine
import UniformTypeIdentifiers

@MainActor
final class WorkspaceStore: ObservableObject {
    static let shared = WorkspaceStore()
    @Published private(set) var archive = WorkspaceArchive()
    @Published private(set) var displays = [WorkspaceDisplay]()
    @Published private(set) var busy = false
    @Published private(set) var syncFolder: URL?
    @Published var message = ""
    @Published var selection: UUID?
    @Published var proportional = UserDefaults.standard.object(forKey: "Paneo.captureRelative") as? Bool ?? true {
        didSet { UserDefaults.standard.set(proportional, forKey: "Paneo.captureRelative") }
    }

    var layoutNames: [String] { names(for: .layout) }
    var customNames: [String] { names(for: .custom) }
    private func names(for kind: WorkspaceProfile.Kind) -> [String] {
        archive.profiles.filter { $0.kind == kind }.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static let localKey = "Paneo.workspaces.local.v2"
    private var canControl: Bool { PaneCommands.shared.running && !PaneoAccess.conflict() && AXIsProcessTrusted() }
    private var syncSession = UUID()
    private static let folderKey = "Paneo.workspaceSyncFolder"
    private var started = false, syncing = false, syncAgain = false
    private var subscriptions = Set<AnyCancellable>()
    private var syncTimer: Timer?
    private var pendingTriggers = Set<UUID>()
    private var triggerTimer: DispatchWorkItem?
    private var observations = [pid_t: AnyObject]()
    private let windowObserver = AccessibilityWindowCreationObserver()
    private let catalog = LayoutHelperWindowCatalog()
    private var cycles = [CGWindowID: WorkspaceCycle]()

    private init() {
        let stored = UserDefaults.standard.data(forKey: Self.localKey)
        if let local = stored ?? UserDefaults.standard.data(forKey: "Paneo.workspaces.v1") {
            do {
                let restored = try WorkspaceArchive.decode(local)
                // Older local caches could contain automation copied from the cloud.
                archive = stored == nil ? restored.portable : restored
                if stored == nil {
                    UserDefaults.standard.set(try archive.encoded(), forKey: Self.localKey)
                    message = paneText("Review automation for existing layouts on this Mac.",
                                       "Проверьте автоматизацию сохранённых раскладок на этом Mac.")
                }
            }
            catch {
                UserDefaults.standard.set(local, forKey: "Paneo.workspaces.unreadableBackup")
                message = paneText("Could not read the saved layouts. A backup was kept.", "Не удалось прочитать раскладки. Сохранена резервная копия.")
            }
        }
        syncFolder = UserDefaults.standard.url(forKey: Self.folderKey)
        displays = Self.connectedDisplays()
    }

    func suspendWindowControl() {
        observations.removeAll()
        triggerTimer?.cancel()
        pendingTriggers.removeAll()
        busy = false
    }

    func start() {
        guard !started else { observeWindows(); return }
        started = true
        displays = Self.connectedDisplays()
        let center = NSWorkspace.shared.notificationCenter
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(650), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.screensChanged() }.store(in: &subscriptions)
        center.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.schedule(.wake) }.store(in: &subscriptions)
        center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let self, self.usesNewWindows else { return }
                self.observeWindows()
                if note.name == NSWorkspace.didLaunchApplicationNotification,
                   let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                   self.allows(app.bundleIdentifier), app.activationPolicy == .regular {
                    self.schedule(.newWindow, bundle: app.bundleIdentifier)
                }
            }.store(in: &subscriptions)
        observeWindows()
        startSync()
    }

    @discardableResult
    func save(_ profile: WorkspaceProfile, replacing original: WorkspaceProfile? = nil) -> Bool {
        guard profile.valid, archive.profiles.first(where: { $0.id == profile.id }) == original else { return false }
        var copy = archive
        copy.save(profile)
        guard commit(copy) else { return false }
        selection = profile.id
        return true
    }

    func remove(_ id: UUID) {
        var copy = archive
        copy.remove(id)
        if commit(copy), selection == id { selection = nil }
    }

    @discardableResult
    private func commit(_ value: WorkspaceArchive, sync: Bool = true) -> Bool {
        do {
            let data = try value.encoded()
            UserDefaults.standard.set(data, forKey: Self.localKey)
            pendingTriggers = pendingTriggers.filter { id in
                guard let old = archive.profiles.first(where: { $0.id == id }) else { return false }
                return value.profiles.contains(old)
            }
            archive = value
            cycles.removeAll()
            if started { observeWindows() }
            if sync { synchronize() }
            return true
        } catch {
            message = paneText("Could not save these layouts.", "Не удалось сохранить раскладки.")
            return false
        }
    }

    func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Paneo Layouts.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var copy = archive.portable
            copy.deleted = [:]
            try copy.encoded().write(to: url, options: .atomic)
            message = paneText("Layouts exported.", "Раскладки экспортированы.")
        } catch { message = error.localizedDescription }
    }

    func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let incoming = try WorkspaceArchive.read(url).portable
            var copy = archive
            for var profile in incoming.profiles {
                // Imported commands are inert until the user opts in on this Mac.
                if copy.profiles.contains(where: { $0.id == profile.id }) || copy.deleted[profile.id.uuidString] != nil {
                    profile.id = UUID()
                }
                copy.save(profile)
            }
            if commit(copy) {
                selection = copy.profiles.last?.id
                message = paneText("Imported \(incoming.profiles.count) commands. Automatic triggers are off.",
                                   "Импортировано команд: \(incoming.profiles.count). Автозапуск выключен.")
            }
        } catch {
            message = paneText("This is not a supported Paneo layouts file.", "Формат файла раскладок Paneo не поддерживается.")
        }
    }

    func configureSync() {
        if syncFolder != nil {
            syncSession = UUID()
            syncTimer?.invalidate()
            syncTimer = nil
            syncFolder = nil
            UserDefaults.standard.removeObject(forKey: Self.folderKey)
            message = paneText("Sync stopped. Local layouts were kept.", "Синхронизация выключена. Раскладки остались на Mac.")
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = paneText("Choose the same iCloud Drive folder on each Mac. Window titles sync; automation stays on this Mac and resets for changed layouts.",
                                 "Выберите одну папку iCloud Drive на всех Mac. Заголовки окон синхронизируются. Автоматизация действует только на этом Mac и сбрасывается при получении изменений.")
        let cloud = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        if FileManager.default.fileExists(atPath: cloud.path) { panel.directoryURL = cloud }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        syncFolder = url
        UserDefaults.standard.set(url, forKey: Self.folderKey)
        startSync()
    }

    private func startSync() {
        guard syncFolder != nil else { return }
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.synchronize() }
        }
        syncTimer?.tolerance = 4
        synchronize()
    }

    func synchronize() {
        guard let folder = syncFolder else { return }
        guard !syncing else { syncAgain = true; return }
        syncing = true
        let local = archive, session = syncSession
        let file = folder.appendingPathComponent("Paneo-layouts-v1.json")
        Task {
            defer {
                syncing = false
                if syncAgain { syncAgain = false; synchronize() }
            }
            do {
                let merged = try await Task.detached(priority: .utility) {
                    try WorkspaceArchive.sync(local, file: file)
                }.value
                guard session == syncSession, folder == syncFolder else { return }
                // A local edit while the file coordinator waited wins over this stale snapshot.
                guard local == archive else { syncAgain = true; return }
                if merged != archive {
                    UserDefaults.standard.set(try archive.encoded(), forKey: "Paneo.workspaces.beforeSync")
                    let requiresReview = merged.profiles.contains { $0.kind == .layout && !local.profiles.contains($0) }
                    if commit(merged, sync: false), requiresReview {
                        message = paneText("Synced layouts changed. Review Automation to enable triggers and app actions on this Mac.",
                                           "Раскладки изменились. Включите триггеры и действия с приложениями в разделе «Автоматизация» на этом Mac.")
                    }
                }
            } catch {
                guard session == syncSession, folder == syncFolder else { return }
                message = paneText("Cannot sync layouts. Check the folder and file format.",
                                   "Не удалось синхронизировать раскладки. Проверьте папку и формат файла.")
            }
        }
    }

    // MARK: - Screen and window events

    private static func displayID(_ screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return "name:" + screen.localizedName }
        return CFUUIDCreateString(nil, uuid) as String
    }

    private static func connectedDisplays() -> [WorkspaceDisplay] {
        NSScreen.screens.compactMap { screen -> WorkspaceDisplay? in
            let frame = screen.adjustedVisibleFrame(false, true).intersection(screen.frame)
            let bounds = frame.isValidWindowFrame ? frame : screen.visibleFrame
            guard bounds.isValidWindowFrame else { return nil }
            return WorkspaceDisplay(id: displayID(screen), name: screen.localizedName, frame: bounds.screenFlipped)
        }.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
    }

    private func screensChanged() {
        let old = Set(displays.map(\.id))
        displays = Self.connectedDisplays()
        let current = Set(displays.map(\.id))
        if current != old {
            cycles.removeAll()
            schedule(.connected, changed: current.subtracting(old))
            schedule(.disconnected, changed: old.subtracting(current))
        }
    }

    private func allows(_ bundle: String?) -> Bool {
        guard let bundle, !bundle.isEmpty, bundle != Bundle.main.bundleIdentifier,
              Defaults.disabledApps.typedValue?.contains(bundle) != true,
              Defaults.fullIgnoreBundleIds.typedValue?.contains(bundle) != true,
              !(Defaults.todo.userEnabled && Defaults.todoMode.enabled && Defaults.todoApplication.value == bundle)
        else { return false }
        return AppControlAccess.mayControl(bundleIdentifier: bundle)
    }

    private var usesNewWindows: Bool {
        archive.profiles.contains { $0.kind == .layout && $0.trigger == .newWindow }
    }

    private func observeWindows() {
        guard usesNewWindows, canControl else { observations.removeAll(); return }
        var active = Set<pid_t>()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isTerminated {
            let pid = app.processIdentifier
            guard pid != getpid(), let bundle = app.bundleIdentifier, allows(bundle) else { continue }
            active.insert(pid)
            guard observations[pid] == nil else { continue }
            observations[pid] = windowObserver.observeWindowCreation(pid: pid, onReady: {}, onWindowCreated: { [weak self] window in
                guard self?.canControl == true else { return }
                window.setMessagingTimeout(0.06)
                guard window.isStandardWindow == true else { return }
                self?.schedule(.newWindow, bundle: bundle)
            }, onFailed: { [weak self] in self?.observations[pid] = nil })
        }
        observations = observations.filter { active.contains($0.key) }
    }

    private func schedule(_ trigger: WorkspaceTrigger, changed: Set<String> = [], bundle: String? = nil) {
        guard canControl else { pendingTriggers.removeAll(); return }
        for profile in archive.profiles where profile.kind == .layout && profile.trigger == trigger {
            switch trigger {
            case .connected, .disconnected:
                guard !changed.isEmpty, profile.triggerDisplay.isEmpty || changed.contains(profile.triggerDisplay) else { continue }
            case .newWindow:
                guard let bundle, allows(bundle), profile.entries.contains(where: { $0.bundle.isEmpty || $0.bundle == bundle })
                else { continue }
            default: break
            }
            pendingTriggers.insert(profile.id)
        }
        if !pendingTriggers.isEmpty { drainTriggers(after: trigger == .wake ? 1.5 : 0.6) }
    }

    private func drainTriggers(after delay: TimeInterval) {
        triggerTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.pendingTriggers.isEmpty else { return }
            guard self.canControl else { self.pendingTriggers.removeAll(); return }
            if self.busy { self.drainTriggers(after: 0.35); return }
            let id = self.pendingTriggers.removeFirst()
            if let profile = self.archive.profiles.first(where: { $0.id == id && $0.trigger != .manual }) {
                self.run(profile, automatic: true)
            }
            if !self.pendingTriggers.isEmpty { self.drainTriggers(after: 0.35) }
        }
        triggerTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Capture

    private typealias Snapshot = LayoutHelperWindowSnapshot

    /// A fresh catalog enumerates and queries apps off the event loop, with
    /// bounded AX reads. Wait for the AX phase, not just the CG placeholders.
    private func inventory(_ completion: @escaping ([Snapshot]) -> Void) {
        catalog.clear()
        catalog.didUpdate = { [weak self] in
            guard let self, self.catalog.hasCurrentInventory, !self.catalog.isRefreshing else { return }
            let windows = NSScreen.screens.flatMap { self.catalog.windows(on: $0) }.filter {
                $0.pid != getpid() && $0.isLayoutWindow == true && $0.element != nil && self.allows($0.bundleID)
            }
            self.catalog.clear()
            completion(windows)
        }
        catalog.refresh()
    }

    func capture() { capture(display: nil) }

    func capture(display: String?, custom: Bool = false) {
        guard !busy, checkAccess() else { return }
        busy = true
        let screens = Self.connectedDisplays()
        let front = custom ? frontWindow()?.getWindowId() : nil
        inventory { [weak self] windows in
            guard let self else { return }
            self.busy = false
            guard self.checkAccess() else { return }
            let entries = windows.compactMap { window -> WorkspaceEntry? in
                guard !window.isMinimized, !custom || front == window.id,
                      let screen = WorkspaceDisplay.containing(window.frame, in: screens),
                      display == nil || display == screen.id else { return nil }
                let app = NSRunningApplication(processIdentifier: window.pid)?.localizedName ?? window.bundleID
                var step = WorkspaceStep.capture(frame: window.frame, display: screen, relative: self.proportional)
                if custom {
                    step.destination = "current"
                    step.displayName = ""
                    return WorkspaceEntry(steps: [step])
                }
                return WorkspaceEntry(bundle: window.bundleID, appName: app, title: window.title,
                                      rule: .loose, steps: [step])
            }
            guard !entries.isEmpty else {
                self.message = paneText("No movable windows found.", "Нет доступных окон.")
                return
            }
            let name = custom ? paneText("Position", "Позиция") : paneText("Workspace", "Раскладка")
            let profile = WorkspaceProfile(kind: custom ? .custom : .layout, name: name, entries: entries)
            self.message = paneText("Saved \(entries.count) window(s).", "Сохранено окон: \(entries.count).")
            self.save(profile)
        }
    }

    private func checkAccess() -> Bool {
        guard AXIsProcessTrusted() else {
            message = paneText("Allow Paneo in Privacy & Security → Accessibility.",
                               "Разрешите Paneo доступ в разделе «Конфиденциальность и безопасность» → «Универсальный доступ».")
            return false
        }
        guard PaneCommands.shared.running, !PaneoAccess.conflict() else {
            message = paneText("Paneo is paused. Close Rectangle before arranging windows.",
                               "Paneo приостановлен. Закройте Rectangle, чтобы управлять окнами.")
            return false
        }
        return true
    }

    /// Clicking Test in Settings makes Paneo key. Use the first normal window
    /// behind Settings; never redirect an ignored front app to a different app.
    private func frontWindow() -> AccessibilityElement? {
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() {
            guard allows(app.bundleIdentifier) else { return nil }
            return AccessibilityElement.getFrontWindowElement()
        }
        for info in WindowUtil.getWindowList(forceRefresh: true) where info.pid != getpid() && info.level == 0 && info.alpha > 0 {
            guard let app = NSRunningApplication(processIdentifier: info.pid), app.activationPolicy == .regular,
                  allows(app.bundleIdentifier), let window = AccessibilityElement.getWindowElement(info.id),
                  window.isStandardWindow == true else { continue }
            return window
        }
        return nil
    }

    // MARK: - Apply

    private struct Placement {
        var element: AccessibilityElement
        var id: CGWindowID
        var before: CGRect
        var target: CGRect
        var bounds: CGRect
        var cycle: WorkspaceCycle
    }

    private func plan(entry: WorkspaceEntry, window: AccessibilityElement, before: CGRect, screens: [WorkspaceDisplay],
                      sourceID: String? = nil, automatic: Bool = false) -> Placement? {
        guard before.isValidWindowFrame, let id = window.getWindowId(), let pid = window.pid, pid != getpid(),
              let source = screens.first(where: { $0.id == sourceID }) ?? WorkspaceDisplay.containing(before, in: screens)
        else { return nil }
        let result = WorkspaceCycle.plan(entry: entry, pid: pid, current: before, source: source,
                                         displays: screens, cycle: automatic ? nil : cycles[id])
        guard result.target.isValidWindowFrame else { return nil }
        return Placement(element: window, id: id, before: before, target: result.target, bounds: result.bounds, cycle: result.cycle)
    }

    private struct Request {
        let entry: WorkspaceEntry
        let element: AccessibilityElement
        var sourceID: String?
    }

    /// The animator may still have queued AX writes after cancellation. Re-read
    /// frames only once that queue has drained, before capturing the undo group.
    private func apply(_ requests: [Request], profile: WorkspaceProfile, automatic: Bool = false,
                       hide: Set<String> = []) {
        guard !requests.isEmpty, canControl, archive.profiles.contains(profile) else {
            busy = false
            if requests.isEmpty { message = paneText("No matching windows.", "Подходящих окон нет.") }
            return
        }
        busy = true
        let animator = WindowAnimator.shared
        animator.cancel()
        animator.afterPendingWrites(cancellation: { [weak self] in self?.busy = false }) { [weak self] in
            guard let self else { return }
            defer { self.busy = false }
            guard self.canControl, self.archive.profiles.contains(profile) else { return }
            let screens = Self.connectedDisplays()
            let placements = requests.compactMap { request -> Placement? in
                let window = request.element
                guard self.allows(window.bundleIdentifier),
                      profile.launch || window.isMinimized != true,
                      window.axElement.getValue(NSAccessibility.Attribute(rawValue: "AXFullScreen")) as? Bool != true else { return nil }
                return self.plan(entry: request.entry, window: window, before: window.frame, screens: screens,
                                 sourceID: request.sourceID, automatic: automatic)
            }
            guard self.canControl else { return }
            self.place(placements, raise: profile.raise, restoreMinimized: profile.launch)
            guard !placements.isEmpty, self.canControl, self.archive.profiles.contains(profile) else { return }
            for bundle in hide where self.allows(bundle) {
                NSRunningApplication.runningApplications(withBundleIdentifier: bundle).forEach { $0.hide() }
            }
        }
    }

    private func place(_ placements: [Placement], raise: Bool, restoreMinimized: Bool) {
        guard !placements.isEmpty else {
            message = paneText("No matching windows.", "Подходящих окон нет.")
            return
        }
        if cycles.count > 500 { cycles.removeAll() }
        PaneHistory.shared.capture(placements.map(\.element))
        var applied = 0
        for placement in placements {
            guard canControl else { return }
            let element = placement.element
            if restoreMinimized && element.isMinimized == true { element.axElement.setValue(.minimized, false) }
            let alignment = ImmediateWindowPlacement(screenFrame: placement.bounds, sharedEdges: nil,
                                                       constrainToScreen: true, gap: 0)
            element.setImmediateFrame(placement.target, from: placement.before, sizeFirst: true, placement: alignment)
            var cycle = placement.cycle
            cycle.accepted = element.frame
            if cycle.accepted.isValidWindowFrame {
                cycles[placement.id] = cycle
                if cycle.accepted.isNear(placement.target) || cycle.accepted != placement.before { applied += 1 }
            }
        }
        if raise && canControl {
            placements.reversed().forEach { $0.element.raise() }
            placements.first?.element.bringToFront()
        }
        message = paneText("Applied to \(applied) of \(placements.count) windows.",
                           "Размещено окон: \(applied) из \(placements.count).")
    }

    private func profile(_ name: String, kind: WorkspaceProfile.Kind) -> WorkspaceProfile? {
        archive.profiles.first { $0.kind == kind && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func runLayout(named name: String) {
        if let item = profile(name, kind: .layout) { run(item, automatic: false) }
    }

    private func run(_ item: WorkspaceProfile, automatic: Bool) {
        guard !busy, checkAccess(), archive.profiles.contains(item), !automatic || item.trigger != .manual else { return }
        busy = true
        let front = item.frontmost ? frontWindow()?.bundleIdentifier : nil
        let requested = Set(item.entries.map(\.bundle).filter { allows($0) && (!item.frontmost || $0 == front) })
        var launching = Set<String>()
        if item.launch {
            for bundle in requested {
                guard canControl else { busy = false; return }
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
                if running.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = item.raise
                    launching.insert(bundle)
                    NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
                } else {
                    running.filter(\.isHidden).forEach { $0.unhide() }
                }
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        func collect() {
            guard canControl, archive.profiles.contains(item) else { busy = false; return }
            inventory { [weak self] inventory in
                guard let self else { return }
                guard self.canControl, self.archive.profiles.contains(item) else { self.busy = false; return }
                let windows = inventory.filter { (item.launch || !$0.isMinimized) && (!item.frontmost || $0.bundleID == front) }
                if !launching.isSubset(of: Set(windows.map(\.bundleID))), ProcessInfo.processInfo.systemUptime < deadline {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { collect() }
                    return
                }
                let matched = item.matches(windows.map { WorkspaceProfile.Window(bundle: $0.bundleID, title: $0.title) })
                let requests = windows.indices.compactMap { index -> Request? in
                    guard let entry = matched[index], let element = windows[index].accessibilityElement() else { return nil }
                    return Request(entry: item.entries[entry], element: element)
                }
                let keep = requested.union(matched.keys.map { windows[$0].bundleID })
                let hide = item.hideOthers && !item.frontmost ? Set(windows.map(\.bundleID)).subtracting(keep) : []
                self.apply(requests, profile: item, automatic: automatic, hide: hide)
            }
        }
        if launching.isEmpty { collect() }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { collect() } }
    }

    private func customRequest(named name: String, window: AccessibilityElement, screen: NSScreen?) -> (WorkspaceProfile, Request)? {
        guard canControl, let item = profile(name, kind: .custom), let entry = item.entries.first, allows(window.bundleIdentifier),
              window.isStandardWindow == true, window.isMinimized != true,
              window.axElement.getValue(NSAccessibility.Attribute(rawValue: "AXFullScreen")) as? Bool != true else { return nil }
        return (item, Request(entry: entry, element: window, sourceID: screen.map(Self.displayID)))
    }

    func runCustom(named name: String) {
        guard !busy, checkAccess() else { return }
        guard let window = frontWindow(), let (item, request) = customRequest(named: name, window: window, screen: nil) else {
            message = paneText("Select a movable window first.", "Сначала выберите доступное окно.")
            return
        }
        apply([request], profile: item)
    }

    func runCustom(named name: String, window: AccessibilityElement, screen: NSScreen) {
        guard !busy, checkAccess(), let (item, request) = customRequest(named: name, window: window, screen: screen) else { return }
        apply([request], profile: item)
    }

    func previewCustom(named name: String, window: AccessibilityElement, screen: NSScreen) -> CGRect? {
        guard let (_, request) = customRequest(named: name, window: window, screen: screen) else { return nil }
        return plan(entry: request.entry, window: window, before: window.frame, screens: Self.connectedDisplays(),
                    sourceID: request.sourceID)?.target.screenFlipped
    }
}
