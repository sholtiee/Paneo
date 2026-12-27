import AppKit
import MASShortcut

/// Mission Control moves the window under a held title bar when switching
/// Spaces. Keep the matching mouse-up available even during app termination.
@MainActor
final class PaneSpaceTransfer {
    static let nextKey = "paneSystemNextSpace"
    static let previousKey = "paneSystemPreviousSpace"

    private var hold: SpaceTitleBarHold?

    func move(_ window: AccessibilityElement, next: Bool) -> Bool {
        guard hold?.isActive != true, NSEvent.pressedMouseButtons == 0,
              let bar = window.titleBarFrame, bar.isValidWindowFrame else { return false }
        let custom = ShortcutCycle.shortcut(forDefaultsKey: next ? Self.nextKey : Self.previousKey)
        let flags = (custom?.modifierFlags ?? .control).intersection([.command, .control, .shift, .option])
        guard !flags.isEmpty, let key = CGKeyCode(exactly: custom?.keyCode ?? (next ? 124 : 123)) else { return false }
        window.bringToFront()
        window.raise()
        let candidates = [0.5, 0.62, 0.38, 0.72, 0.28].map {
            CGPoint(x: bar.minX + bar.width * $0, y: bar.minY + min(9, bar.height / 2))
        }
        let point = candidates.first { point in
            guard let element = AccessibilityElement(point)?.getSelfOrChildElementRecursively(point),
                  element.windowElement == window,
                  element.isWindow == true || element.isToolbar == true || element.isGroup == true
                    || element.isStaticText == true || element.isTitleBarSpacer(in: bar) else { return false }
            return !TitleBarManager.isInsideInteractiveControl(element.axElement, window: window.windowId, at: point)
        }
        guard let point,
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left),
              let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else { return false }

        down.flags = []
        up.flags = []
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        keyDown.flags = CGEventFlags(rawValue: UInt64(flags.rawValue))
        keyUp.flags = keyDown.flags
        guard NSEvent.pressedMouseButtons == 0 else { return false }
        let transfer = SpaceTitleBarHold(mouseUp: up, cursor: NSEvent.mouseLocation.screenFlipped,
                                         keyDown: keyDown, keyUp: keyUp)
        hold = transfer
        transfer.begin(with: down)
        return true
    }

    func release() {
        hold?.release()
        hold = nil
    }
}

/// A blocked main thread (e.g. waiting for an AX reply) must never extend
/// a synthetic drag. Each transfer owns its events; only its queue can post
/// them or consume the release. Shutdown waits for that same queue.
private final class SpaceTitleBarHold: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Paneo.SpaceTitleBarHold", qos: .userInteractive)
    private let mouseUp: CGEvent
    private let cursor: CGPoint
    private let keyDown: CGEvent
    private let keyUp: CGEvent
    private var active = false

    init(mouseUp: CGEvent, cursor: CGPoint, keyDown: CGEvent, keyUp: CGEvent) {
        self.mouseUp = mouseUp
        self.cursor = cursor
        self.keyDown = keyDown
        self.keyUp = keyUp
    }

    var isActive: Bool { queue.sync { active } }

    func begin(with mouseDown: CGEvent) {
        queue.sync {
            let start = DispatchTime.now()
            let deadline = start + .milliseconds(660)
            active = true
            // Retain the token until the deadline, even if its owner goes away.
            queue.asyncAfter(deadline: deadline) { [self] in finish() }
            mouseDown.post(tap: .cghidEventTap)
            queue.asyncAfter(deadline: start + .milliseconds(60)) { [self] in
                guard active, DispatchTime.now() < deadline else { return }
                keyDown.post(tap: .cghidEventTap)
                keyUp.post(tap: .cghidEventTap)
            }
        }
    }

    func release() {
        queue.sync { finish() }
    }

    private func finish() {
        guard active else { return }
        active = false
        let now = CGEvent(source: nil)?.location ?? mouseUp.location
        let moved = hypot(now.x - mouseUp.location.x, now.y - mouseUp.location.y) > 4
        if moved { mouseUp.location = now }
        mouseUp.post(tap: .cghidEventTap)
        if !moved { CGWarpMouseCursorPosition(cursor) }
    }
}
