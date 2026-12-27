import Cocoa

func paneText(_ en: String, _ ru: String) -> String {
    (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").hasPrefix("ru") ? ru : en
}

/// Coordinates here (as for AX) are global, top-left, in points. Keep the title
/// bar reachable even for an application with a minimum larger than the screen.
enum DeskGeometry {
    static func usable(_ frame: CGRect) -> Bool {
        !frame.isNull && !frame.isInfinite && !frame.isEmpty &&
        [frame.origin.x, frame.origin.y, frame.size.width, frame.size.height].allSatisfy(\.isFinite)
    }

    static func recover(_ rect: CGRect, on displays: [CGRect]) -> CGRect? {
        guard usable(rect), let best = displays.filter(usable).max(by: {
            let a = $0.intersection(rect), b = $1.intersection(rect)
            return a.width * a.height < b.width * b.height
        }) else { return nil }
        let width = min(rect.width, best.width), height = min(rect.height, best.height)
        return CGRect(x: max(best.minX, min(rect.minX, best.maxX - width)),
                      y: max(best.minY, min(rect.minY, best.maxY - height)), width: width, height: height)
    }

    static func hasHandle(_ rect: CGRect, on displays: [CGRect]) -> Bool {
        guard usable(rect) else { return false }
        let handle = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(28, rect.height))
        return displays.contains { screen in
            let intersection = screen.intersection(handle)
            return intersection.width >= min(76, rect.width) && intersection.height >= min(14, rect.height)
        }
    }
}

struct ReversibleStack<Item> {
    private(set) var past: [Item] = []
    private(set) var future: [Item] = []
    let capacity: Int
    init(capacity: Int = 40) { self.capacity = max(1, capacity) }
    mutating func record(_ item: Item) {
        future.removeAll()
        if past.count == capacity { past.removeFirst() }
        past.append(item)
    }
    mutating func take(redo: Bool) -> Item? { redo ? future.popLast() : past.popLast() }
    mutating func putBack(_ item: Item, redo: Bool) {
        if redo { past.append(item) } else { future.append(item) }
    }
}

@MainActor
final class PaneHistory {
    static let shared = PaneHistory()

    private struct Entry {
        let element: AccessibilityElement
        let pid: pid_t
        let rect: CGRect
        let id: CGWindowID?
        init?(_ window: AccessibilityElement, knownFrame: CGRect? = nil) {
            guard let process = window.pid, process != getpid() else { return nil }
            let frame = knownFrame ?? window.frame
            guard DeskGeometry.usable(frame) else { return nil }
            pid = process
            element = window
            id = window.windowId
            rect = frame
        }
    }

    private var stack = ReversibleStack<[Entry]>()
    private var revision: UInt64 = 0
    private var pendingReplay = false
    var canUndo: Bool { !stack.past.isEmpty }
    var canRedo: Bool { !stack.future.isEmpty }

    func capture(_ windows: [AccessibilityElement]) {
        guard !windows.isEmpty else { return }
        let entries = windows.compactMap { Entry($0) }
        if !entries.isEmpty { revision &+= 1; stack.record(entries) }
    }

    func capture(_ window: AccessibilityElement, frame: CGRect) {
        guard let item = Entry(window, knownFrame: frame) else { return }
        revision &+= 1
        stack.record([item])
    }

    func replay(redo: Bool) {
        guard !pendingReplay else { return }
        guard let entries = redo ? stack.future.last : stack.past.last else { NSSound.beep();return }
        let expected = revision
        pendingReplay = true
        let animator = WindowAnimator.shared
        let pending = entries.map { animator.destination(for:$0.element) }
        for item in entries { animator.cancel(for:item.element) }
        animator.afterPendingWrites(cancellation:{ [weak self] in
            self?.pendingReplay = false
        }) { [weak self] in
            guard let self else { return }
            defer { self.pendingReplay = false }
            guard self.revision == expected, PaneCommands.shared.running, AXIsProcessTrusted(), !PaneoAccess.conflict() else { return }
            _ = self.stack.take(redo:redo)
            self.revision &+= 1
            let screens = NSScreen.screens.map { $0.visibleFrame.screenFlipped }
            var reverse: [Entry] = []
            for (entry, logical) in zip(entries,pending) {
                let w = entry.element
                guard w.pid == entry.pid, w.windowId == entry.id, let app = w.bundleIdentifier,
                      Defaults.disabledApps.typedValue?.contains(app) != true,
                      AppControlAccess.mayControl(bundleIdentifier: app), w.isWindow == true, w.isFullScreen != true,
                      let current = Entry(w,knownFrame:logical), current.rect != entry.rect else { continue }
                let destination = DeskGeometry.hasHandle(entry.rect, on: screens)
                    ? entry.rect : DeskGeometry.recover(entry.rect, on: screens)
                guard let destination else { continue }
                w.setFrame(destination)
                let applied = w.frame
                if DeskGeometry.usable(applied), applied != current.rect {
                    reverse.append(current)
                    if let id = w.windowId { AppDelegate.windowHistory.lastRectangleActions.removeValue(forKey: id) }
                }
            }
            if reverse.isEmpty { NSSound.beep() }
            else { self.stack.putBack(reverse,redo:redo) }
        }
    }

    func recover() {
        guard PaneCommands.shared.running else { return }
        let screens = NSScreen.screens.map { $0.visibleFrame.screenFlipped }
        var moves: [(AccessibilityElement, CGRect)] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != getpid() && !app.isHidden {
            guard let id = app.bundleIdentifier, AppControlAccess.mayControl(bundleIdentifier: id),
                  Defaults.disabledApps.typedValue?.contains(id) != true else { continue }
            let proxy = AccessibilityElement(app.processIdentifier)
            proxy.setMessagingTimeout(0.06)
            for w in proxy.windowElements ?? [] where w.isStandardWindow == true && w.isMinimized != true && w.isFullScreen != true {
                if PaneStash.shared.contains(w) { continue }
                let rect = w.frame
                if !DeskGeometry.hasHandle(rect, on: screens), let safe = DeskGeometry.recover(rect, on: screens) {
                    moves.append((w, safe))
                }
            }
        }
        capture(moves.map(\.0))
        for (window, frame) in moves { window.setFrame(frame) }
    }
}
