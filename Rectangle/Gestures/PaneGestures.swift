import AppKit
import Combine
import MASShortcut

@MainActor
final class PaneGestures: ObservableObject {
    static let shared = PaneGestures()
    private static let key = "Paneo.gestureOptions.v2"

    @Published var options: GestureOptions {
        didSet {
            guard oldValue != options else { return }
            if let data = try? JSONEncoder().encode(options) { UserDefaults.standard.set(data, forKey: Self.key) }
            refresh(force: true)
        }
    }

    @Published private(set) var mouseConflict = false
    private var effective = GestureOptions()
    private var ignoredApps = Set<String>()
    private var running = false
    private var recording = false
    private var sleeping = false
    private var observers = Set<AnyCancellable>()
    private var monitor: ActiveEventMonitor?
    private var generation = 0
    private var session: GestureSession?
    private var dropArbiter = GestureDropArbiter()
    private var flags: NSEvent.ModifierFlags = []
    private var trail = GestureTrail()
    private let overlay = GestureOverlay()

    private init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.data(forKey: Self.key) {
            options = (try? JSONDecoder().decode(GestureOptions.self, from: saved)) ?? GestureOptions()
        } else if let old = defaults.data(forKey: "Paneo.gestureOptions.v1"),
                  let converted = try? GestureOptions.migrateNames(old, in: WorkspaceStore.shared.archive) {
            options = converted
            if let data = try? JSONEncoder().encode(converted) { defaults.set(data, forKey: Self.key) }
        } else { options = GestureOptions() }
    }

    func start() {
        guard !running else { return }
        running = true
        let workspace = NSWorkspace.shared.notificationCenter
        observe(.shortcutRecording) { [weak self] notification in
            self?.recording = notification.object as? Bool ?? false
            self?.refresh()
        }
        observe(.frontAppChanged) { [weak self] _ in self?.refresh() }
        observe(.windowSnapping) { [weak self] _ in self?.refresh() }
        observe(.windowActionWillExecute) { [weak self] notification in
            guard let request = notification.object as? ExecutionParameters, request.source == .keyboardShortcut,
                  self?.session?.source != .nativeDrag else { return }
            self?.cancel()
        }
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }.store(in: &observers)
        observe(NSApplication.didChangeScreenParametersNotification) { [weak self] _ in self?.cancel() }
        observe(NSWorkspace.activeSpaceDidChangeNotification, in: workspace) { [weak self] _ in self?.cancel() }
        observe(NSWorkspace.sessionDidResignActiveNotification, in: workspace) { [weak self] _ in
            self?.sleeping = true
            self?.refresh()
        }
        observe(NSWorkspace.sessionDidBecomeActiveNotification, in: workspace) { [weak self] _ in
            self?.sleeping = false
            self?.refresh()
        }
        refresh()
    }

    func stop() {
        running = false
        observers.removeAll()
        sleeping = false
        recording = false
        refresh(force: true)
    }

    private func observe(_ name: Notification.Name, in center: NotificationCenter = .default,
                         _ handler: @escaping (Notification) -> Void) {
        center.publisher(for: name).receive(on: DispatchQueue.main).sink(receiveValue: handler).store(in: &observers)
    }

    private func refresh(force: Bool = false) {
        // A mouse shortcut and a gesture both use head-insert taps. Give the
        // shortcut priority regardless of which monitor happened to start last.
        var reserved = Set<GestureTrigger>()
        if options.bindings.contains(where: { $0.1.enabled && $0.1.button >= 3 }) {
            for shortcut in ShortcutCycle.shortcutsByAction().values {
                guard let number = MouseButtonShortcut.buttonNumber(forKeyCode: shortcut.keyCode) else { continue }
                var trigger = GestureTrigger(shortcut.modifierFlags.gestureKeys, button: number + 1)
                trigger.enabled = true
                reserved.insert(trigger)
            }
        }
        let next = options.excluding(reserved)
        if mouseConflict != (next != options) { mouseConflict = next != options }
        let excluded = Defaults.disabledApps.typedValue ?? []
        let ignored = ApplicationToggle.shortcutsDisabled || ApplicationToggle.frontAppId.map(excluded.contains) == true
        let listen = running && next.anyEnabled && !sleeping && !recording && !ignored
        guard force || effective != next || ignoredApps != excluded || listen != (monitor?.running == true) else { return }
        effective = next
        ignoredApps = excluded
        generation += 1
        monitor?.stop()
        monitor = nil
        cancel()
        trail = GestureTrail()
        guard listen else { return }
        flags = NSEvent.modifierFlags.gestureKeys
        let excludedPIDs = NSWorkspace.shared.runningApplications.compactMap { app -> pid_t? in
            guard let id = app.bundleIdentifier, excluded.contains(id) else { return nil }
            return app.processIdentifier
        }
        let filter = GestureInput(effective, excludedPIDs: Set(excludedPIDs + [getpid()]))
        let token = generation
        monitor = ActiveEventMonitor(mask: filter.mask, filterer: filter.filter) { [weak self] event in
            guard let self, self.generation == token else { return }
            self.handle(event, input: filter)
        }
        monitor?.start()
    }

    private func cancel() {
        if let session, session.changed { session.element.setFrame(session.initial) }
        session = nil
        overlay.hide()
    }

    private func finish() {
        guard let current = session else { return }
        session = nil
        overlay.hide()
        if current.changed {
            if let id = current.windowID { AppDelegate.windowHistory.lastRectangleActions.removeValue(forKey: id) }
        } else {
            current.commit()
        }
    }

    /// Called synchronously on the main thread by either monitor. Check the
    /// actual release point, not the last drag sample. Record ownership before
    /// dispatching an action, which can re-enter notification handlers.
    @discardableResult
    func resolveLeftRelease(_ event: NSEvent, from observer: GestureDropArbiter.Observer) -> Bool {
        let stamp = event.timestamp
        guard !dropArbiter.alreadyClaimed(stamp) else {
            // The edge monitor may have run before the tap delivered mouse-down.
            if let current = session, current.source == .nativeDrag, current.startTime <= stamp { cancel() }
            return false
        }
        guard running, monitor?.running == true, !ApplicationToggle.shortcutsDisabled,
              !NSScreen.screens.isEmpty else { return true }
        let current = session.flatMap { $0.startTime <= stamp ? $0 : nil }
        let point = event.cgEvent?.location ?? NSEvent.mouseLocation.screenFlipped
        var ownsButton = false
        if let current {
            switch current.source {
            case .nativeDrag:
                let eligible = current.moved && options.acceptsDrag(event.modifierFlags)
                current.action = eligible ? current.drops.first { $0.frame.contains(point.screenFlipped) }?.action : nil
            case .pointer(_, 1): ownsButton = true
            default: break
            }
        }
        let dragging = current?.source == .nativeDrag
        guard options.dragEnabled || ownsButton || dragging else { return true }
        let owner = dropArbiter.claim(stamp, from: observer,
                                      explicit: ownsButton || (dragging && current?.action != nil))
        if owner == .explicit, let current {
            if ownsButton { pointer(current, point: point, time: stamp, final: true) }
            finish()
        } else if dragging {
            cancel()
        }
        return owner == .edge
    }

    private func begin(_ source: GestureSource, point: CGPoint, event: NSEvent) {
        cancel()
        let id: CGWindowID?
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           let value = event.cgEvent?.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent), value > 0 {
            id = CGWindowID(exactly: value)
        } else { id = nil }
        let quick = source == .pointer(.quick, 0) ? trail.origin(at: event.timestamp, fallback: point) : nil
        session = GestureSession(source: source, location: point, eventID: id, time: event.timestamp,
                                 options: options, quickOrigin: quick)
        if let session, source == .scroll || isRadial(source) { aim(session, at: point) }
    }

    private func isRadial(_ source: GestureSource) -> Bool {
        if case .pointer(.radial, _) = source { return true }
        return false
    }

    private func handle(_ event: NSEvent, input: GestureInput) {
        guard running, !NSScreen.screens.isEmpty, !ApplicationToggle.shortcutsDisabled else { cancel(); return }
        if session == nil && event.type == .keyDown { return }
        let previous = flags
        flags = event.modifierFlags.gestureKeys
        let point = event.cgEvent?.location ?? NSEvent.mouseLocation.screenFlipped
        switch event.type {
        case .keyDown:
            // A keyboard shortcut that shares modifiers must never also throw a window.
            if event.keyCode == 53 || session?.source != .nativeDrag { cancel() }
        case .flagsChanged:
            if let current = session {
                switch current.source {
                case .nativeDrag:
                    if current.moved { updateDrag(current, point: point) }
                    return
                case .pointer(let task, let button):
                    if button != 0 { return }
                    if effective.task(for: flags) == task { return }
                    if previous.isSuperset(of: flags) {
                        pointer(current, point: point, time: event.timestamp, final: true)
                        finish()
                        return
                    }
                    cancel()
                case .scroll:
                    if !options.trackpad.matches(flags, button: 0) { finish() }
                    return
                }
            }
            guard flags.isStrictSuperset(of: previous), NSEvent.pressedMouseButtons == 0,
                  let task = effective.task(for: flags) else { return }
            begin(.pointer(task, 0), point: point, event: event)
        case .mouseMoved:
            if options.quick.enabled { trail.record(point, time: event.timestamp) }
            if let current = session, case .pointer(let task, 0) = current.source {
                // A Space or event-tap transition may have swallowed key-up.
                guard effective.task(for: flags) == task else {
                    if current.changed { finish() } else { cancel() }
                    return
                }
                pointer(current, point: point, time: event.timestamp, final: false)
            }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            guard !input.excludes(event) else { cancel(); return }
            let button = event.buttonNumber + 1
            if let task = effective.task(for: flags, button: button) {
                begin(.pointer(task, button), point: point, event: event)
            } else if event.type == .leftMouseDown && options.dragEnabled {
                begin(.nativeDrag, point: point, event: event)
            } else { cancel() }
        case .leftMouseUp:
            resolveLeftRelease(event, from: .gestures)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .rightMouseUp, .otherMouseUp:
            guard let current = session else { return }
            let released = [.rightMouseUp, .otherMouseUp].contains(event.type)
            switch current.source {
            case .pointer(_, let button) where button == event.buttonNumber + 1:
                pointer(current, point: point, time: event.timestamp, final: released)
            case .nativeDrag where event.buttonNumber == 0:
                if current.moved || (options.acceptsDrag(flags) && current.hasMoved()) {
                    updateDrag(current, point: point)
                }
            default: return
            }
            if released { finish() }
        case .scrollWheel:
            guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.began), !input.excludes(event), options.trackpad.matches(flags, button: 0) {
                begin(.scroll, point: point, event: event)
            }
            guard let current = session, current.source == .scroll else { return }
            if event.phase.contains(.cancelled) { cancel(); return }
            let scale: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            current.delta.x += scale * event.scrollingDeltaX
            current.delta.y += scale * event.scrollingDeltaY
            aim(current, at: point)
            if event.phase.contains(.ended) { finish() }
        default: break
        }
    }

    private func pointer(_ current: GestureSession, point: CGPoint, time: TimeInterval, final: Bool) {
        guard case .pointer(let task, _) = current.source else { return }
        switch task {
        case .move, .resize: current.adjust(to: point, time: time, final: final)
        case .radial, .quick:
            current.delta = CGPoint(x: point.x - current.origin.x, y: point.y - current.origin.y)
            if task == .quick {
                current.action = time - current.startTime <= 0.45 ? options.selection(delta: current.delta, quick: true)?.1 : nil
            } else { aim(current, at: point) }
        }
    }

    private func aim(_ current: GestureSession, at point: CGPoint) {
        let display = NSScreen.screens.first { $0.frame.contains(point.screenFlipped) } ?? current.startingScreen
        var selected = options.selection(delta: current.delta)
        if display != current.startingScreen, let direction = selected?.0,
           display.visibleFrame.insetBy(dx: display.visibleFrame.width * 0.4,
                                        dy: display.visibleFrame.height * 0.4).contains(point.screenFlipped) {
            selected = (direction, .window(.center), false)
        }
        if options.showReticle {
            overlay.aim(at: current.origin.screenFlipped, in: current.startingScreen.visibleFrame, selection: selected)
        }
        guard current.action != selected?.1 || current.screen != display else { return }
        current.screen = display
        current.action = selected?.1
        overlay.show(current.action.flatMap(current.preview))
    }

    private func updateDrag(_ current: GestureSession, point: CGPoint) {
        let cursor = point.screenFlipped
        guard options.acceptsDrag(flags), let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) else {
            current.action = nil
            current.drops.removeAll()
            overlay.hide()
            return
        }
        let rebuild = current.drops.isEmpty || current.screen != screen
        if rebuild {
            current.screen = screen
            current.drops.removeAll()
            current.panel = nil
            let visible = screen.visibleFrame
            let panelActions = options.panelActions.filter { $0 != .disabled }
            if options.panelEnabled, !panelActions.isEmpty {
                let frame = options.panelPlacement.frame(around: cursor, in: visible, count: panelActions.count)
                current.panel = frame
                let cells = SnapPanelLocation.cells(in: frame, count: panelActions.count)
                for (action, cell) in zip(panelActions, cells) {
                    current.drops.append(GestureDrop(action: action, frame: cell, preview: current.preview(action)))
                }
            }
            if options.targetsEnabled {
                var occupied = [current.panel].compactMap { $0 }
                for id in options.targets {
                    let action = GestureAction.custom(id)
                    guard let preview = current.preview(action), preview.isValidWindowFrame, visible.intersects(preview),
                          let frame = GestureDrop.placeTarget(over: preview, visible: visible, excluding: occupied) else { continue }
                    current.drops.append(GestureDrop(action: action, frame: frame, preview: preview))
                    occupied.append(frame)
                }
            }
        }
        let drop = current.drops.first { $0.frame.contains(cursor) }
        current.action = drop?.action
        overlay.draw(drops: current.drops, panel: current.panel, selected: drop, force: rebuild)
        overlay.show(drop?.preview)
    }
}
