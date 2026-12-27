import AppKit

struct PaneExtraPreferences: Codable, Equatable {
    var enabled = true
    var tabs = true
    var showIcon = true
    var iconSize = 18
    var randomColor = false
    var reserveSpace = false
    var showDelay = 0.2
    var hideDelay = 0.3
    var showCommand = false
    var hideCommand = false
    var hideOnLeave = true
    var revealOnActivate = true
    var releaseMoved = true
    var releaseOnAction = true
    var animate = true
    var fallback = true
    var sliver = 2
    var bulkEdge = "nearest"
    var nudge = 20

    var thickness: CGFloat { showIcon ? CGFloat(max(12, min(32, iconSize)) + 6) : 7 }
}

@MainActor
final class PaneStash: NSObject, ObservableObject {
    static let shared = PaneStash()

    @MainActor
    final class Item: Identifiable {
        let id = UUID()
        let window: AccessibilityElement
        let pid: pid_t
        let windowID: CGWindowID?
        let app: NSRunningApplication
        let name: String
        let side: PaneSide
        let screen: NSScreen
        var home: CGRect
        var parked: CGRect?
        var minimized = false
        var shown = true
        var hasEntered = false
        var tab: NSPanel?
        var tabFrame = CGRect.null
        var animation: Timer?
        var color = NSColor.systemBlue
        let randomHue = CGFloat.random(in: 0...1)

        init?(_ window: AccessibilityElement, side: PaneSide, screen: NSScreen) {
            guard let pid = window.pid, pid != getpid(),
                  let app = NSRunningApplication(processIdentifier: pid), app.launchDate != nil,
                  let windowID = window.windowId, windowID != 0, window.isWindow == true, window.isSheet != true, window.isSystemDialog != true,
                  window.isFullScreen != true, window.isMinimized != true,
                  !app.isHidden, window.axElement.isValueSettable(.position) != false else { return nil }
            if let bundle = app.bundleIdentifier,
               Defaults.disabledApps.typedValue?.contains(bundle) == true || !AppControlAccess.mayControl(bundleIdentifier: bundle) {
                return nil
            }
            let frame = window.frame
            guard frame.isValidWindowFrame else { return nil }
            self.window = window
            self.pid = pid
            self.app = app
            self.windowID = windowID
            self.name = [app.localizedName, window.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            self.side = side
            self.screen = screen
            home = frame
        }
    }

    private static let preferenceKey = "paneExtrasPreferences"
    private static let recoveryKey = "paneStashRecovery"
    @Published var preferences: PaneExtraPreferences {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(preferences), forKey: Self.preferenceKey)
            if !preferences.enabled { restoreAll() }
            else if !items.isEmpty {
                if oldValue.sliver != preferences.sliver || oldValue.fallback != preferences.fallback {
                    for item in items where !item.shown {
                        show(item, activate: false, animated: false)
                        hide(item, animated: false)
                    }
                }
                refreshTabs()
            }
        }
    }
    @Published private(set) var items: [Item] = []
    private var started = false
    private var deferredRecovery: [StashRecovery] = []
    private var recoveryRetry: Timer?
    private var monitor: PassiveEventMonitor?
    private var timer: Timer?
    private var pending: DispatchWorkItem?
    private weak var lastContact: Item?
    private weak var current: Item?
    private var pendingHide: [UUID: DispatchWorkItem] = [:]
    private var suppressActivationUntil: TimeInterval = 0

    private override init() {
        let data = UserDefaults.standard.data(forKey: Self.preferenceKey) ?? Data()
        preferences = (try? JSONDecoder().decode(PaneExtraPreferences.self, from: data)) ?? .init()
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        if let data = UserDefaults.standard.data(forKey: Self.recoveryKey),
           let saved = try? JSONDecoder().decode([StashRecovery].self, from: data) {
            deferredRecovery = saved
        }
        recoverInterruptedStash()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(terminate), name: NSApplication.willTerminateNotification, object: nil)
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        workspace.addObserver(self, selector: #selector(appClosed(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
    }

    @objc private func terminate() { stop() }

    func stop() {
        started = false
        recoveryRetry?.invalidate()
        recoveryRetry = nil
        restoreAll()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func contains(_ window: AccessibilityElement) -> Bool { items.contains { $0.window == window } }

    func prepareForMove(_ window: AccessibilityElement) {
        guard let item = items.first(where: { $0.window == window }) else { return }
        if preferences.releaseOnAction { remove([item]) }
        else { show(item, activate: false, animated: false) }
    }

    func run(_ id: String, window: AccessibilityElement?, windows: (NSScreen) -> [AccessibilityElement]) -> Bool {
        guard preferences.enabled else { return false }
        let edge = id.split(separator: "-").compactMap { PaneSide(rawValue: String($0)) }.first
        if id.hasPrefix("stash-") {
            guard let window else { return false }
            if let item = items.first(where: { $0.window == window }) {
                if edge == item.side { hide(item); return true }
                if edge != nil { remove([item]) }
            }
            guard let screen = ScreenDetection().detectScreens(using: window)?.currentScreen else { return false }
            let list = edge != nil ? [window] : windows(screen).filter { id != "stash-all-but-front" || $0 != window }
            let additions = list.compactMap { candidate -> Item? in
                guard !contains(candidate) else { return nil }
                let direction = edge ?? PaneSide(rawValue: preferences.bulkEdge)
                    ?? nearestSide(to: candidate.frame, in: screen.visibleFrame.screenFlipped)
                return Item(candidate, side: direction, screen: screen)
            }
            guard !additions.isEmpty else { return false }
            PaneHistory.shared.capture(additions.map(\.window))
            items.append(contentsOf: additions)
            refreshTabs()
            for item in additions {
                WindowAnimator.shared.cancel(for: item.window)
                hide(item, animated: additions.count == 1)
            }
            return additions.contains { !$0.shown }
        }

        let group = items.filter { edge == nil || $0.side == edge }
        guard !group.isEmpty else { return false }
        if id == "unstash" {
            guard let item = group.first(where: { $0.window == window }) ?? current ?? group.last else { return false }
            remove([item])
            item.window.bringToFront()
            item.window.raise()
        } else if id.hasPrefix("unstash-") {
            remove(group)
        } else if id.hasPrefix("cycle-") {
            let from = group.firstIndex { $0 === current }
            let selected = group[((from ?? -1) + 1) % group.count]
            for item in group where item !== selected && item.shown { hide(item, animated: false) }
            show(selected)
        } else if id.hasPrefix("toggle-") {
            if group.contains(where: { $0.shown }) {
                for item in group where item.shown { hide(item, animated: group.count == 1) }
            } else {
                for item in group { show(item, activate: item === group.last, animated: group.count == 1) }
            }
        } else { return false }
        return true
    }

    private func nearestSide(to frame: CGRect, in bounds: CGRect) -> PaneSide {
        let offsets: [(PaneSide, CGFloat)] = [(.left, frame.minX - bounds.minX), (.right, bounds.maxX - frame.maxX),
                                              (.up, frame.minY - bounds.minY), (.down, bounds.maxY - frame.maxY)]
        return offsets.min { $0.1 < $1.1 }?.0 ?? .left
    }

    func restoreAll() { if !items.isEmpty { remove(items) } }

    func remove(_ group: [Item], restore: Bool = true) {
        for item in group {
            let interrupted = item.animation != nil
            item.animation?.invalidate()
            item.animation = nil
            pendingHide.removeValue(forKey: item.id)?.cancel()
            if restore, !item.app.isTerminated {
                if let record = recoveryRecord(item) {
                    let result = record.restore(launch: item.app.launchDate, allowed: mayControl(item.app),
                                                displays: visibleDisplays, interrupted: interrupted,
                                                window: .found(item.window))
                    if result == .retry { deferredRecovery.append(record) }
                } else if mayControl(item.app) {
                    restorePosition(item)
                }
            }
            if item === lastContact { pending?.cancel(); lastContact = nil }
            if item === current { current = nil }
            item.tab?.orderOut(nil)
            item.tab = nil
        }
        let ids = Set(group.map(\.id))
        items.removeAll { ids.contains($0.id) }
        refreshTabs()
        saveRecovery()
    }

    private var visibleDisplays: [CGRect] { NSScreen.screens.map { $0.visibleFrame.screenFlipped } }

    private func mayControl(_ app: NSRunningApplication) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard let bundle = app.bundleIdentifier else { return !AppControlAccess.limitedToChosenApps }
        return AppControlAccess.mayControl(bundleIdentifier: bundle)
    }

    private func safeHome(_ item: Item) -> CGRect {
        let displays = NSScreen.screens.map { $0.visibleFrame.screenFlipped }
        if DeskGeometry.hasHandle(item.home, on: displays) { return item.home }
        return DeskGeometry.recover(item.home, on: displays) ?? item.home
    }

    private func restorePosition(_ item: Item) {
        if item.minimized { item.window.axElement.setValue(.minimized, false) }
        let frame = item.window.frame
        let home = safeHome(item)
        // Do not undo a manual move that completed before the next observer tick.
        let visible = NSScreen.screens.map { $0.visibleFrame.screenFlipped }
        guard !DeskGeometry.hasHandle(frame, on: visible)
                || item.parked != nil || !item.shown else { return }
        if frame.size == home.size { item.window.axElement.setValue(.position, home.origin) }
        else { item.window.setFrame(home) }
    }

    private func hiddenEnough(_ frame: CGRect, on displays: [CGRect], sliver: CGFloat) -> Bool {
        guard frame.isValidWindowFrame else { return false }
        return displays.allSatisfy {
            let cut = frame.intersection($0)
            return cut.isEmpty || min(cut.width, cut.height) <= sliver + 2
        }
    }

    /// Avoid covering a neighbouring display. Standard AppKit windows often
    /// refuse an upward move through the menu bar, so try an outer corner next.
    private func parkingTargets(_ item: Item, displays: [CGRect], sliver: CGFloat) -> [CGRect] {
        let screen = item.screen.frame.screenFlipped
        var candidates = [ExtraGeometry.stashed(item.home, at: item.side, screen: screen, sliver: sliver)]
        if preferences.fallback {
            for edge in [PaneSide.left, .right] {
                var corner = ExtraGeometry.stashed(item.home, at: edge, screen: screen, sliver: sliver)
                corner.origin.y = screen.maxY - max(24, sliver)
                candidates.append(corner)
            }
        }
        return candidates.filter { hiddenEnough($0, on: displays, sliver: sliver) }
    }

    private func hide(_ item: Item, animated: Bool = true) {
        guard item.shown, mayControl(item.app) else { return }
        item.animation?.invalidate()
        item.animation = nil
        let actual = item.window.frame
        if item.parked == nil, !actual.isNear(item.home), DeskGeometry.hasHandle(actual, on: NSScreen.screens.map({ $0.visibleFrame.screenFlipped })) {
            if preferences.releaseMoved { remove([item], restore: false); return }
            item.home = actual
        }
        pendingHide.removeValue(forKey: item.id)?.cancel()
        let displays = NSScreen.screens.map { $0.frame.screenFlipped }
        let sliver = CGFloat(max(0, min(64, preferences.sliver)))
        let targets = parkingTargets(item, displays: displays, sliver: sliver)
        item.shown = false
        item.hasEntered = false
        item.parked = targets.first
        suppressActivationUntil = ProcessInfo.processInfo.systemUptime + 0.4
        saveRecovery()
        updateAppearance(item)
        let complete: () -> Void = { [weak self, weak item] in
            guard let self, let item else { return }
            for target in targets {
                item.window.axElement.setValue(.position, target.origin)
                let actual = item.window.frame
                if self.hiddenEnough(actual, on: displays, sliver: sliver) {
                    item.parked = actual
                    self.saveRecovery()
                    return
                }
            }
            // Loss of AX permission can make both the move and the read fail.
            // Keep the parked target until the fallback can be confirmed.
            guard self.mayControl(item.app) else { return }
            item.window.axElement.setValue(.position, item.home.origin)
            item.minimized = true
            self.saveRecovery()
            item.window.axElement.setValue(.minimized, true)
            guard let minimized = item.window.isMinimized else { return }
            item.minimized = minimized
            if minimized { item.parked = nil }
            else {
                item.shown = true
                self.remove([item])
            }
            self.saveRecovery()
        }
        if let first = targets.first, animated, item.side != .up {
            move(item, to: first, completion: complete)
        } else { complete() }
    }

    func show(_ item: Item, activate: Bool = true, animated: Bool = true) {
        guard mayControl(item.app) else { return }
        pendingHide.removeValue(forKey: item.id)?.cancel()
        item.animation?.invalidate()
        item.animation = nil
        if item.minimized {
            item.window.axElement.setValue(.minimized, false)
            guard item.window.isMinimized == false else { return }
            item.minimized = false
        }
        item.shown = true
        item.hasEntered = false
        current = item
        let target = safeHome(item)
        if activate {
            if item.app.isHidden { item.app.unhide() }
            item.window.bringToFront()
            item.window.raise()
        }
        updateAppearance(item)
        let complete: () -> Void = { [weak self, weak item] in
            guard let self, let item else { return }
            item.window.axElement.setValue(.position, target.origin)
            guard DeskGeometry.hasHandle(item.window.frame, on: self.visibleDisplays) else {
                item.shown = false
                self.updateAppearance(item)
                return
            }
            item.parked = nil
            self.saveRecovery()
        }
        if animated, item.parked != nil { move(item, to: target, completion: complete) }
        else { complete() }
    }

    private func move(_ item: Item, to target: CGRect, completion: @escaping () -> Void) {
        let start = item.window.frame
        guard preferences.animate, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              start.isValidWindowFrame, !start.isNear(target) else { completion(); return }
        let began = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak item] timer in
            MainActor.assumeIsolated {
                guard let item else { timer.invalidate(); return }
                let elapsed = ProcessInfo.processInfo.systemUptime - began
                let t = min(1.0, elapsed / 0.16)
                if t >= 1 {
                    timer.invalidate()
                    item.animation = nil
                    completion()
                    return
                }
                let factor = CGFloat(t * t * (3 - 2 * t))
                let point = CGPoint(x: start.minX + (target.minX - start.minX) * factor,
                                    y: start.minY + (target.minY - start.minY) * factor)
                item.window.axElement.setValue(.position, point)
            }
        }
        item.animation = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func screensChanged() {
        guard !NSScreen.screens.isEmpty else { return }
        let detached = items.filter { !NSScreen.screens.contains($0.screen) }
        if !detached.isEmpty { remove(detached) }
        refreshTabs()
    }

    @objc private func appActivated(_ note: Notification) {
        guard preferences.revealOnActivate, ProcessInfo.processInfo.systemUptime > suppressActivationUntil,
              let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let matches = items.filter { $0.pid == app.processIdentifier }
        guard !matches.contains(where: { $0.shown }),
              let item = matches.first(where: { $0.window.isMainWindow == true }) ?? matches.last else { return }
        show(item, activate: false)
    }

    @objc private func appClosed(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        let closed = items.filter { $0.pid == app.processIdentifier }
        if !closed.isEmpty { remove(closed, restore: false) }
    }

    // MARK: - Edge tabs and hover

    private func refreshTabs() {
        let edges = preferences.enabled && preferences.tabs && preferences.reserveSpace
            ? items.map { ($0.screen.frame, $0.side) } : []
        PaneStashInsets.update(edges, thickness: preferences.thickness)
        guard !items.isEmpty else {
            monitor?.stop(); monitor = nil
            timer?.invalidate(); timer = nil
            pending?.cancel(); pending = nil
            return
        }
        if monitor == nil {
            monitor = PassiveEventMonitor(mask: [.mouseMoved, .flagsChanged, .leftMouseUp]) { [weak self] _ in
                self?.hover()
            }
            monitor?.start()
            timer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.inspectPositions() }
            }
        }
        for item in items {
            let group = items.filter { $0.screen == item.screen && $0.side == item.side }
            let index = group.firstIndex { $0 === item } ?? 0
            let outer = item.screen.frame.screenFlipped
            var frame = ExtraGeometry.tab(at: item.side, screen: outer, index: index,
                                          total: group.count, width: preferences.thickness)
            if !preferences.tabs {
                item.tab?.orderOut(nil)
                item.tab = nil
                let length = item.side.horizontal ? outer.height : outer.width
                let span = length / CGFloat(group.count)
                if item.side.horizontal {
                    frame.origin.y = outer.minY + span * CGFloat(index)
                    frame.size.height = span
                } else {
                    frame.origin.x = outer.minX + span * CGFloat(index)
                    frame.size.width = span
                }
                item.tabFrame = frame
                continue
            }
            item.tabFrame = frame
            let panel = item.tab ?? NSPanel(contentRect: frame.screenFlipped, styleMask: [.borderless, .nonactivatingPanel],
                                            backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.level = .statusBar
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isMovable = false
            panel.hasShadow = false
            panel.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
            panel.setFrame(frame.screenFlipped, display: true)
            let button = PaneStashButton(frame: CGRect(origin: .zero, size: frame.size))
            button.title = ""
            button.toolTip = item.name
            button.setAccessibilityLabel(item.name)
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = min(7, preferences.thickness / 2)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.focusRingType = .none
            if preferences.showIcon, let icon = item.app.icon?.copy() as? NSImage {
                let length = min(preferences.thickness - 6, frame.width - 2, frame.height - 2)
                if length > 0 { icon.size = NSSize(width: length, height: length); button.image = icon }
            }
            if preferences.randomColor {
                item.color = NSColor(calibratedHue: item.randomHue, saturation: 0.7, brightness: 0.9, alpha: 1)
            } else {
                item.color = Self.iconColor(item.app.icon) ?? .controlAccentColor
            }
            button.clicked = { [weak self, weak item] in
                guard let self, let item else { return }
                self.pending?.cancel()
                self.lastContact = item
                if item.shown { self.hide(item) } else { self.show(item) }
            }
            button.releaseWindow = { [weak self, weak item] in
                guard let item else { return }
                self?.remove([item])
            }
            panel.contentView = button
            item.tab = panel
            updateAppearance(item)
            panel.orderFrontRegardless()
        }
    }

    private static func iconColor(_ icon: NSImage?) -> NSColor? {
        guard let image = icon?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: image)
        var best: NSColor?
        for x in [0.25, 0.5, 0.75] {
            for y in [0.25, 0.5, 0.75] {
                guard let sample = bitmap.colorAt(x: Int(Double(bitmap.pixelsWide) * x),
                                                  y: Int(Double(bitmap.pixelsHigh) * y))?.usingColorSpace(.deviceRGB),
                      sample.alphaComponent > 0.5, sample.saturationComponent > (best?.saturationComponent ?? 0.1)
                else { continue }
                best = sample
            }
        }
        return best
    }

    private func updateAppearance(_ item: Item) {
        item.tab?.contentView?.layer?.backgroundColor = item.color.withAlphaComponent(item.shown ? 1 : 0.78).cgColor
        item.tab?.contentView?.layer?.borderWidth = item.shown ? 2 : 0
        item.tab?.contentView?.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
        objectWillChange.send()
    }

    private func atEdge(_ item: Item, point: CGPoint) -> Bool {
        guard item.tabFrame.contains(point) else { return false }
        let frame = item.screen.frame.screenFlipped
        switch item.side {
        case .left: return point.x < frame.minX + 2
        case .right: return point.x >= frame.maxX - 2
        case .up: return point.y < frame.minY + 2
        case .down: return point.y >= frame.maxY - 2
        }
    }

    private func hover() {
        guard NSEvent.pressedMouseButtons == 0, !NSScreen.screens.isEmpty else { return }
        let point = NSEvent.mouseLocation.screenFlipped
        let command = NSEvent.modifierFlags.contains(.command)
        let contact = items.first { item in
            guard atEdge(item, point: point) else { return false }
            return item.shown
                ? !preferences.hideOnLeave && (!preferences.hideCommand || command)
                : !preferences.showCommand || command
        }
        if contact !== lastContact {
            pending?.cancel()
            lastContact = contact
            if let item = contact {
                let showing = !item.shown
                let work = DispatchWorkItem { [weak self, weak item] in
                    guard let self, let item, self.lastContact === item, item.shown != showing,
                          NSEvent.pressedMouseButtons == 0, !NSScreen.screens.isEmpty,
                          self.atEdge(item, point: NSEvent.mouseLocation.screenFlipped) else { return }
                    showing ? self.show(item) : self.hide(item)
                }
                pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + (showing ? preferences.showDelay : preferences.hideDelay),
                                              execute: work)
            }
        }
        guard preferences.hideOnLeave else { return }
        for item in items where item.shown {
            let inside = item.home.insetBy(dx: -1, dy: -1).contains(point)
            if inside { item.hasEntered = true }
            if inside || item.tabFrame.contains(point) || (preferences.hideCommand && !command) {
                pendingHide.removeValue(forKey: item.id)?.cancel()
            } else if pendingHide[item.id] == nil {
                // A window can be some distance from its tab; let the pointer reach it.
                let delay = item.hasEntered ? preferences.hideDelay : max(0.7, preferences.hideDelay)
                let work = DispatchWorkItem { [weak self, weak item] in
                    guard let self, let item else { return }
                    self.pendingHide.removeValue(forKey: item.id)
                    guard NSEvent.pressedMouseButtons == 0, item.shown else { return }
                    self.hide(item)
                }
                pendingHide[item.id] = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
    }

    private func inspectPositions() {
        guard !items.isEmpty, NSEvent.pressedMouseButtons == 0, !NSScreen.screens.isEmpty else { return }
        let ids = items.compactMap(\.windowID)
        let snapshot = ids.isEmpty ? [] : WindowUtil.getWindowList(ids: ids, forceRefresh: true)
        let displays = NSScreen.screens.map { $0.visibleFrame.screenFlipped }
        var released: [Item] = []
        for item in items where item.animation == nil {
            if item.app.isTerminated { released.append(item); continue }
            let info = snapshot.first { $0.id == item.windowID && $0.pid == item.pid }
            // AX returns nil for both a closed window and a denied read.
            // Never discard the recovery record on an indeterminate read.
            guard mayControl(item.app) else { continue }
            if info == nil, item.windowID != nil, item.window.isWindow == false { released.append(item); continue }
            if item.minimized {
                if item.window.isMinimized == false, DeskGeometry.hasHandle(item.window.frame, on: displays) {
                    item.minimized = false
                    item.shown = true
                    updateAppearance(item)
                    saveRecovery()
                }
                continue
            }
            let frame = info?.frame ?? item.window.frame
            guard frame.isValidWindowFrame, !frame.isNear(item.parked ?? item.home, tolerance: 4),
                  DeskGeometry.hasHandle(frame, on: displays) else { continue }
            if preferences.releaseMoved { released.append(item) }
            else {
                item.shown = true
                item.parked = nil
                item.home = frame
                updateAppearance(item)
                saveRecovery()
            }
        }
        if !released.isEmpty { remove(released, restore: false) }
    }

    // MARK: - Recovery after an interrupted session

    private func recoveryRecord(_ item: Item) -> StashRecovery? {
        guard let launch = item.app.launchDate, let id = item.windowID,
              item.parked != nil || item.minimized else { return nil }
        return StashRecovery(pid: item.pid, launchDate: launch, window: id, home: item.home,
                             parked: item.parked, minimized: item.minimized)
    }

    private func saveRecovery() {
        let active = items.compactMap(recoveryRecord)
        deferredRecovery = StashRecovery.remaining(deferredRecovery, replacingWith: active)
        let records = deferredRecovery + active
        if records.isEmpty { UserDefaults.standard.removeObject(forKey: Self.recoveryKey) }
        else if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: Self.recoveryKey)
        }
        // Per-app permission can return while the main service stays active.
        if started, !deferredRecovery.isEmpty, recoveryRetry == nil {
            recoveryRetry = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.recoveryRetry = nil
                    self?.recoverInterruptedStash()
                }
            }
        }
    }

    private func recoverInterruptedStash() {
        guard !deferredRecovery.isEmpty else { return }
        let displays = visibleDisplays
        deferredRecovery = deferredRecovery.filter { record in
            guard let app = NSRunningApplication(processIdentifier: record.pid), !app.isTerminated else { return false }
            return record.restore(launch: app.launchDate, allowed: mayControl(app), displays: displays,
                                  window: findWindow(record)) == .retry
        }
        saveRecovery()
    }

    private func findWindow(_ record: StashRecovery) -> StashRecovery.Lookup {
        let app = AccessibilityElement(record.pid)
        app.setMessagingTimeout(0.15)
        guard let windows = app.windowElements else { return .unavailable }
        var unresolved = false
        for window in windows {
            guard let id = window.windowId else { unresolved = true; continue }
            if id == record.window { return .found(window) }
        }
        // A minimized window or an app on another Space can be temporarily
        // omitted from AXWindows. Confirm absence with the window server too.
        if unresolved { return .unavailable }
        let info = WindowUtil.getWindowList(ids: [record.window], forceRefresh: true)
        return info.contains { $0.pid == record.pid && $0.id == record.window } ? .unavailable : .gone
    }
}

/// Persisted records keep the original JSON layout. A missing AX result is
/// inconclusive: only a stale identity or a verified usable window ends recovery.
struct StashRecovery: Codable, Equatable {
    let pid: pid_t
    let launchDate: Date
    let window: CGWindowID
    let home: CGRect
    let parked: CGRect?
    let minimized: Bool

    enum Outcome { case restored, stale, retry }
    enum Lookup { case found(AccessibilityElement), unavailable, gone }

    static func remaining(_ deferred: [Self], replacingWith active: [Self]) -> [Self] {
        deferred.filter { old in
            !active.contains { $0.pid == old.pid && $0.launchDate == old.launchDate && $0.window == old.window }
        }
    }

    func restore(launch: Date?, allowed: Bool, displays: [CGRect], interrupted: Bool = false,
                 window lookup: @autoclosure () -> Lookup) -> Outcome {
        guard let launch else { return .retry }
        guard launch == launchDate, home.isValidWindowFrame else { return .stale }
        guard allowed, !displays.isEmpty else { return .retry }
        let element: AccessibilityElement
        switch lookup() {
        case .unavailable: return .retry
        case .gone: return .stale
        case .found(let resolved): element = resolved
        }
        guard let actualPID = element.pid, let actualID = element.windowId else { return .retry }
        guard actualPID == pid, actualID == window else { return .stale }
        if minimized {
            guard let stillMinimized = element.isMinimized else { return .retry }
            if stillMinimized {
                element.axElement.setValue(.minimized, false)
                guard element.isMinimized == false else { return .retry }
            }
        }
        let before = element.frame
        guard before.isValidWindowFrame else { return .retry }
        // The user may already have brought this window back themselves.
        if !interrupted, parked?.isNear(before) != true, DeskGeometry.hasHandle(before, on: displays) { return .restored }
        guard let target = DeskGeometry.hasHandle(home, on: displays)
                ? home : DeskGeometry.recover(home, on: displays) else { return .retry }
        element.setImmediateFrame(target, from: before, sizeFirst: true)
        let after = element.frame
        guard DeskGeometry.hasHandle(after, on: displays), !after.isNear(before) || after.isNear(target) else {
            return .retry
        }
        return .restored
    }
}

@MainActor
private final class PaneStashButton: NSButton {
    var clicked: (() -> Void)?
    var releaseWindow: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked?() }
    override func rightMouseDown(with event: NSEvent) { releaseWindow?() }
    override func accessibilityPerformPress() -> Bool { clicked?(); return true }
}

/// Geometry calculations can run on a worker. Publish just an immutable
/// snapshot of reserved edges, never an AX element, panel or main-actor item.
enum PaneStashInsets {
    private static let lock = NSLock()
    private static var slots: [(CGRect, PaneSide)] = []
    private static var width: CGFloat = 0

    static func update(_ edges: [(CGRect, PaneSide)], thickness: CGFloat) {
        lock.withLock {
            slots = edges
            width = thickness
        }
    }

    static func apply(_ area: CGRect, on screen: NSScreen) -> CGRect {
        let frame = screen.frame
        let (edges, thickness) = lock.withLock { (slots, width) }
        let used = Set(edges.compactMap { $0.0 == frame ? $0.1 : nil })
        guard !used.isEmpty else { return area }
        // AppKit coordinates; a Dock or menu bar inset may already be larger.
        let left = used.contains(.left) ? max(area.minX, frame.minX + thickness) : area.minX
        let right = used.contains(.right) ? min(area.maxX, frame.maxX - thickness) : area.maxX
        let bottom = used.contains(.down) ? max(area.minY, frame.minY + thickness) : area.minY
        let top = used.contains(.up) ? min(area.maxY, frame.maxY - thickness) : area.maxY
        guard right > left, top > bottom else { return area }
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }
}
