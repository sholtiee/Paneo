import AppKit

/// Called only on ActiveEventMonitor's serial tap thread. No accessibility queries
/// or UI work here. A captured click keeps its drag and release as one sequence.
final class GestureInput {
    let options: GestureOptions
    private let excludedPIDs: Set<pid_t>
    private var held = Set<Int>()
    private var scrolling = false
    private var momentum = false

    init(_ options: GestureOptions, excludedPIDs: Set<pid_t> = []) {
        self.options = options
        self.excludedPIDs = excludedPIDs
    }

    /// The session tap sometimes knows the destination before AppKit dispatch.
    /// The AX hit-test verifies its bundle again on the main thread.
    func excludes(_ event: NSEvent) -> Bool {
        guard let raw = event.cgEvent?.getIntegerValueField(.eventTargetUnixProcessID),
              let pid = pid_t(exactly: raw), pid > 0 else { return false }
        return excludedPIDs.contains(pid)
    }

    var mask: NSEvent.EventTypeMask {
        var result: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        let bindings = options.bindings.filter { $0.1.enabled }
        if bindings.contains(where: { $0.1.button == 0 }) { result.insert(.mouseMoved) }
        if !bindings.isEmpty || options.dragEnabled {
            result.formUnion([.leftMouseDown, .leftMouseDragged, .leftMouseUp,
                              .rightMouseDown, .rightMouseDragged, .rightMouseUp,
                              .otherMouseDown, .otherMouseDragged, .otherMouseUp])
        }
        if options.trackpad.enabled { result.insert(.scrollWheel) }
        return result
    }

    func filter(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let button = event.buttonNumber + 1
            if !excludes(event), options.task(for: event.modifierFlags, button: button) != nil {
                held.insert(button)
                return true
            }
            held.remove(button)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return held.contains(event.buttonNumber + 1)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return held.remove(event.buttonNumber + 1) != nil
        case .scrollWheel:
            guard event.hasPreciseScrollingDeltas else { return false }
            if !event.momentumPhase.isEmpty {
                let consume = momentum
                if event.momentumPhase.contains(.ended) { momentum = false }
                return consume
            }
            if event.phase.contains(.began) {
                scrolling = !excludes(event) && options.trackpad.matches(event.modifierFlags, button: 0)
                momentum = scrolling
            }
            let consume = scrolling
            if !event.phase.intersection([.ended, .cancelled]).isEmpty { scrolling = false }
            return consume
        default: break
        }
        return false
    }
}

enum GestureSource: Equatable {
    case pointer(GestureTask, Int)
    case scroll
    case nativeDrag
}

@MainActor
final class GestureSession {
    let source: GestureSource
    let element: AccessibilityElement
    let windowID: CGWindowID?
    let initial: CGRect
    let origin: CGPoint
    let startTime: TimeInterval
    let resize: GestureResize?
    let startingScreen: NSScreen
    var lastFrame: CGRect
    var lastTime: TimeInterval = 0
    var screen: NSScreen
    var delta = CGPoint.zero
    var action: GestureAction?
    var changed = false
    var moved = false
    var drops = [GestureDrop]()
    var panel: CGRect?
    var initialServerFrame: CGRect?

    init?(source: GestureSource, location: CGPoint, eventID: CGWindowID?, time: TimeInterval,
          options: GestureOptions, quickOrigin: CGPoint?) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(location.screenFlipped) }),
              let window = AccessibilityElement.getWindowElementUnderCursor(at: location, eventWindowID: eventID),
              let pid = window.pid, pid != getpid(), let app = window.bundleIdentifier,
              Defaults.disabledApps.typedValue?.contains(app) != true,
              AppControlAccess.mayControl(bundleIdentifier: app),
              window.isSheet != true, window.isFullScreen != true, window.isMinimized != true else { return nil }
        let frame = window.frame
        guard frame.isValidWindowFrame else { return nil }
        self.source = source
        element = window
        initial = frame
        lastFrame = frame
        windowID = window.getWindowId()
        startTime = time
        self.screen = screen
        startingScreen = screen
        origin = quickOrigin ?? location
        if case .pointer(.resize, _) = source {
            guard window.isResizable() else { return nil }
            resize = GestureResize(source: frame, minimum: window.minimumSize, pointer: location,
                                   screen: screen.adjustedVisibleFrame().screenFlipped, options: options)
        } else {
            resize = nil
        }
        if source == .nativeDrag {
            initialServerFrame = windowID.flatMap { WindowUtil.getWindowFrame(id: $0) }
        }
    }

    func preview(_ action: GestureAction) -> CGRect? {
        switch action {
        case .disabled, .layout, .command: return nil
        case .custom:
            guard let name = action.customName(in: WorkspaceStore.shared.archive) else { return nil }
            return WorkspaceStore.shared.previewCustom(named: name, window: element, screen: screen)
        case .window(let action):
            guard let calculation = WindowCalculationFactory.calculationsByAction[action] else { return nil }
            let window = Window(id: windowID, rect: initial.screenFlipped)
            let ignoreTodo = windowID.map { TodoManager.isTodoWindow($0) } ?? false
            let last = source == .nativeDrag ? nil : windowID.flatMap { AppDelegate.windowHistory.lastRectangleActions[$0] }
            let parameters = WindowCalculationParameters(window: window,
                usableScreens: UsableScreens(currentScreen: screen, numScreens: 1),
                action: action, lastAction: last, ignoreTodo: ignoreTodo)
            guard var result = calculation.preview(parameters) else { return nil }
            GapTargetAdjuster().adjust(&result, action: action, windowId: windowID)
            return result.rect.isValidWindowFrame ? result.rect : nil
        }
    }

    func commit() {
        guard let action, action != .disabled, element.frame.isValidWindowFrame,
              let app = element.bundleIdentifier, Defaults.disabledApps.typedValue?.contains(app) != true,
              AppControlAccess.mayControl(bundleIdentifier: app), element.isFullScreen != true else { return }
        switch action {
        case .custom:
            guard let name = action.customName(in: WorkspaceStore.shared.archive) else { return }
            WorkspaceStore.shared.runCustom(named: name, window: element, screen: screen)
        case .layout, .command:
            guard let command = action.paneCommand else { return }
            PaneCommands.shared.run(command, on: element, screen: screen, source: source == .nativeDrag ? .dragToSnap : .titleBar)
        case .window(let action):
            let request = ExecutionParameters(action, screen: action.classification == .display ? nil : screen,
                windowElement: element, windowId: windowID, source: source == .nativeDrag ? .dragToSnap : .titleBar,
                preservesFocus: true)
            NotificationCenter.default.post(name: action.notificationName, object: request)
        case .disabled: break
        }
    }

    func adjust(to point: CGPoint, time: TimeInterval, final: Bool) {
        let delta = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard (final || time - lastTime >= 1.0 / 90), (changed || hypot(delta.x, delta.y) >= 3) else { return }
        let frame = resize?.frame(delta: delta) ?? initial.offsetBy(dx: delta.x, dy: delta.y)
        guard frame.isValidWindowFrame, frame != lastFrame else { return }
        if !changed {
            WindowAnimator.shared.cancel(for: element)
            PaneHistory.shared.capture([element])
            changed = true
        }
        element.setImmediateFrame(frame, from: lastFrame, sizeFirst: resize != nil)
        lastFrame = frame
        lastTime = time
    }

    func hasMoved() -> Bool {
        if moved { return true }
        let geometry = WindowDragGeometry(initialFrame: initial, initialServerFrame: initialServerFrame,
            serverFrame: windowID.flatMap { WindowUtil.getWindowFrame(id: $0) }, accessibilityFrame: { self.element.frame })
        // Unsnap restoration can resize a window while the title bar is being dragged.
        moved = geometry?.isMoving == true
        return moved
    }
}
