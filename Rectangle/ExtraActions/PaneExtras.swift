import AppKit

@MainActor
final class PaneExtras {
    static let shared = PaneExtras()
    private let stash = PaneStash.shared
    private var arrow: (window: AccessibilityElement, home: CGRect, frame: CGRect, state: PaneArrowState)?
    private var desktop: [(window: AccessibilityElement, home: CGRect, placed: CGRect)] = []
    private let spaces = PaneSpaceTransfer()

    var commands: [(id: String, title: String)] {
        var result: [(String, String)] = []
        func add(_ id: String, _ en: String, _ ru: String) {
            result.append((id, paneText(en, ru)))
        }
        for (dir, english, russian) in [("left", "Left", "влево"), ("right", "Right", "вправо"),
                                       ("up", "Up", "вверх"), ("down", "Down", "вниз")] {
            add("win-" + dir, "Win Arrow · " + english, "Стрелка Win · " + russian)
            add("snap-" + dir, "Snap " + english, "Прижать " + russian)
            add("nudge-" + dir, "Nudge " + english, "Сдвинуть " + russian)
            add("stash-" + dir, "Stash " + english, "Спрятать " + russian)
        }
        for (name, english, russian) in [("left", "Left", "слева"), ("right", "Right", "справа"),
                                        ("up", "Up", "сверху"), ("down", "Down", "снизу")] {
            add("unstash-" + name, "Unstash " + english, "Вернуть окна " + russian)
            add("cycle-" + name + "-stash", "Cycle " + english + " Stash", "Следующее скрытое окно " + russian)
            add("toggle-" + name + "-stash", "Toggle " + english + " Stash", "Показать или скрыть окна " + russian)
        }
        add("stash-all", "Stash All", "Спрятать все окна")
        add("stash-all-but-front", "Stash All Except One", "Спрятать все окна, кроме активного")
        add("unstash", "Unstash", "Вернуть окно")
        add("unstash-all", "Unstash All", "Вернуть все окна")
        add("cycle-stashed", "Cycle Stashed", "Следующее скрытое окно")
        add("toggle-stashed", "Toggle Stashed", "Показать или скрыть спрятанные окна")
        add("fill-left", "Fill Left", "Заполнить слева")
        add("fill-right", "Fill Right", "Заполнить справа")
        for (name, english, russian) in [("top-left", "Top Left", "слева вверху"),
                                        ("top-right", "Top Right", "справа вверху"),
                                        ("bottom-left", "Bottom Left", "слева внизу"),
                                        ("bottom-right", "Bottom Right", "справа внизу")] {
            add("snap-" + name, "Snap " + english, "Прижать " + russian)
            add("fill-" + name, "Fill " + english, "Заполнить " + russian)
        }
        add("first-fifth", "First Fifth", "Первая пятая")
        add("second-fifth", "Second Fifth", "Вторая пятая")
        add("third-fifth", "Third Fifth", "Третья пятая")
        add("fourth-fifth", "Fourth Fifth", "Четвёртая пятая")
        add("last-fifth", "Last Fifth", "Последняя пятая")
        add("first-sixth", "First Sixth", "Первая шестая")
        add("last-sixth", "Last Sixth", "Последняя шестая")
        add("upper-center", "Upper Center", "По центру вверху")
        add("maximize-width", "Maximize Width", "На всю ширину")
        add("reasonable-size", "Reasonable Size", "Удобный размер")
        add("next-display-centered", "Next Display Centered", "По центру следующего экрана")
        add("prev-display-centered", "Previous Display Centered", "По центру предыдущего экрана")
        add("next-display-ratio", "Next Display · Scale to Fit", "Масштабировать на следующем экране")
        add("prev-display-ratio", "Previous Display · Scale to Fit", "Масштабировать на предыдущем экране")
        add("next-space", "Next Space", "На следующий рабочий стол")
        add("prev-space", "Previous Space", "На предыдущий рабочий стол")
        add("tile1x2", "Left & Right", "Слева и справа")
        add("tile2x1", "Top & Bottom", "Сверху и снизу")
        add("left-and-quarters", "Left & Quarters", "Левая половина и четверти")
        add("right-and-quarters", "Right & Quarters", "Правая половина и четверти")
        add("tile2x2", "Corner Tiles", "По углам")
        add("tile1x3", "Thirds Tiles", "Три столбца")
        add("tile1x4", "Fourths Tiles", "Четыре столбца")
        add("tile2x3", "Sixths Tiles", "Шесть плиток")
        add("app-left-half", "App Left Half", "Все окна приложения слева")
        add("app-right-half", "App Right Half", "Все окна приложения справа")
        add("app-next-display", "App Next Display", "Приложение на следующий экран")
        add("app-prev-display", "App Previous Display", "Приложение на предыдущий экран")
        add("reveal-desktop-edge", "Reveal Desktop Edge", "Показать край рабочего стола")
        add("tidy", "Tidy", "Упорядочить окна")
        return result
    }

    func start() { stash.start() }
    func stop() {
        spaces.release()
        stash.stop()
        restoreDesktop()
        arrow = nil
    }

    func prepareForMove(_ window: AccessibilityElement) { stash.prepareForMove(window) }

    @discardableResult
    func run(_ id: String, window supplied: AccessibilityElement?) -> Bool {
        guard commands.contains(where: { $0.id == id }) else { return false }
        let window = supplied ?? AccessibilityElement.getFrontWindowElement()
        if id.contains("stash") {
            return stash.run(id, window: window) { self.windows(on: $0, front: window) }
        }
        if id == "reveal-desktop-edge", !desktop.isEmpty { restoreDesktop(); return true }
        guard let window else { return false }
        prepareForMove(window)
        guard eligible(window) else { return false }
        let current = window.logicalFrame
        guard current.isValidWindowFrame, let screens = ScreenDetection().detectScreens(using: window) else { return false }
        let screen = screens.currentScreen
        let gap = max(0, Defaults.gapSize.cgFloat)
        let bounds = area(on: screen, gap: gap)
        guard bounds.isValidWindowFrame else { return false }

        if id.hasSuffix("-space") { return spaces.move(window, next: id == "next-space") }
        let cells = ExtraGeometry.tile(id, in: bounds, gap: gap)
        if !cells.isEmpty || id.hasPrefix("app-") || id == "tidy" || id == "reveal-desktop-edge" {
            return arrange(id, cells: cells, front: window, screens: screens, bounds: bounds, gap: gap)
        }

        let target: CGRect
        let fifths = ["first-fifth", "second-fifth", "third-fifth", "fourth-fifth", "last-fifth"]
        let side = PaneSide(rawValue: String(id.split(separator: "-").last ?? ""))
        if let index = fifths.firstIndex(of: id) {
            target = ExtraGeometry.slice(bounds, index: index, count: 5, gap: gap)
        } else if id.hasSuffix("-sixth") {
            target = ExtraGeometry.slice(bounds, index: id == "first-sixth" ? 0 : 5, count: 6, gap: gap)
        } else if id.hasPrefix("nudge-"), let side {
            let step = max(1, min(200, stash.preferences.nudge))
            target = ExtraGeometry.inside(side.nudge(current, by: CGFloat(step)), bounds)
        } else if id.hasPrefix("snap-") {
            target = ExtraGeometry.snap(id, window: current, bounds: bounds)
        } else if id.hasPrefix("fill-") {
            let others = windows(on: screen, front: window).filter { $0 != window }.map(\.frame)
            target = ExtraGeometry.fill(id, bounds: bounds, blockers: others, gap: gap)
        } else if id.hasPrefix("win-"), let side {
            let last = arrow.flatMap { $0.window == window && $0.frame.isNear(current) ? $0 : nil }
            let state = (last?.state ?? .normal).pressing(side)
            let home = last?.home ?? current
            if state == .minimized {
                arrow = nil
                window.axElement.setValue(.minimized, true)
                return window.isMinimized == true
            }
            target = state.frame(in: bounds, normal: home, gap: gap)
            apply([(window, target)])
            arrow = (window, home, window.frame, state)
            return true
        } else if id == "upper-center" {
            var frame = ExtraGeometry.centered(current.size, in: bounds)
            frame.origin.y = bounds.minY
            target = frame
        } else if id == "maximize-width" {
            target = ExtraGeometry.inside(CGRect(x: bounds.minX, y: current.minY, width: bounds.width,
                                                 height: current.height), bounds, shrink: true)
        } else if id == "reasonable-size" {
            target = ExtraGeometry.centered(CGSize(width: min(1280, (bounds.width * 0.8).rounded()),
                                                   height: min(900, (bounds.height * 0.8).rounded())), in: bounds)
        } else {
            guard let adjacent = screens.adjacentScreens else { return false }
            let dest = area(on: id.hasPrefix("next") ? adjacent.next : adjacent.prev, gap: gap)
            if id.hasSuffix("centered") {
                target = ExtraGeometry.centered(current.size, in: dest)
            } else {
                target = scale(current, from: bounds, to: dest)
            }
        }
        arrow = nil
        apply([(window, target)])
        return true
    }

    private func area(on screen: NSScreen, gap: CGFloat) -> CGRect {
        let frame = screen.adjustedVisibleFrame()
        return GapCalculation.applyGaps(frame, gapSize: Float(gap),
                                        skipTopGap: Defaults.skipGapTopEdge.enabled).screenFlipped
    }

    private func scale(_ rect: CGRect, from source: CGRect, to dest: CGRect) -> CGRect {
        let sx = dest.width / source.width, sy = dest.height / source.height
        let target = CGRect(x: dest.minX + (rect.minX - source.minX) * sx,
                            y: dest.minY + (rect.minY - source.minY) * sy,
                            width: rect.width * sx, height: rect.height * sy)
        return ExtraGeometry.inside(target.integral, dest, shrink: true)
    }

    private func eligible(_ window: AccessibilityElement) -> Bool {
        guard window.pid != ProcessInfo.processInfo.processIdentifier, window.isWindow == true,
              window.isSheet != true, window.isSystemDialog != true, window.isMinimized != true,
              window.isFullScreen != true, window.axElement.isValueSettable(.position) != false,
              !(Defaults.todo.userEnabled && TodoManager.isTodoWindow(window)) else { return false }
        if let bundle = window.bundleIdentifier,
           Defaults.disabledApps.typedValue?.contains(bundle) == true || !AppControlAccess.mayControl(bundleIdentifier: bundle) {
            return false
        }
        return true
    }

    /// The window server defines the current Space and front-to-back order;
    /// AXWindows alone can also contain minimized windows and other Spaces.
    private func windows(on screen: NSScreen, front: AccessibilityElement?) -> [AccessibilityElement] {
        let list = WindowUtil.getWindowList(forceRefresh: true).filter {
            $0.level == 0 && $0.alpha > 0 && $0.isOnScreen && $0.frame.intersects(screen.frame.screenFlipped)
        }
        let ids = Set(list.map(\.id))
        var byID: [CGWindowID: AccessibilityElement] = [:]
        let detector = ScreenDetection()
        for item in AccessibilityElement.getAllWindowElements(from: list) {
            item.setMessagingTimeout(0.18)
            guard let id = item.windowId, ids.contains(id), !stash.contains(item),
                  eligible(item), item.isStandardWindow != false, item.isHidden != true,
                  detector.screenContaining(item.frame, screens: NSScreen.screens) == screen else { continue }
            byID[id] = item
        }
        var result = list.compactMap { byID.removeValue(forKey: $0.id) }
        if let front, !stash.contains(front), eligible(front),
           detector.screenContaining(front.frame, screens: NSScreen.screens) == screen {
            result.removeAll { $0 == front }
            result.insert(front, at: 0)
        }
        return result
    }

    private func arrange(_ id: String, cells: [CGRect], front: AccessibilityElement,
                         screens: UsableScreens, bounds: CGRect, gap: CGFloat) -> Bool {
        var list = windows(on: screens.currentScreen, front: front)
        if id.hasPrefix("app-") { list.removeAll { $0.pid != front.pid } }
        guard !list.isEmpty else { return false }
        var frames = cells
        switch id {
        case "app-next-display", "app-prev-display":
            guard let adjacent = screens.adjacentScreens else { return false }
            let dest = area(on: id == "app-next-display" ? adjacent.next : adjacent.prev, gap: gap)
            frames = list.map { DisplayTransfer.transferredRect(window: $0.frame, source: bounds, destination: dest).rect }
        case "app-left-half", "app-right-half":
            let half = ExtraGeometry.cell(bounds, columns: 2, rows: 1, index: id == "app-left-half" ? 0 : 1, gap: gap)
            frames = Array(repeating: half, count: list.count)
        case "tidy":
            let positions = list.map { ($0, $0.frame) }
            list = positions.sorted { ($0.1.midY, $0.1.midX) < ($1.1.midY, $1.1.midX) }.map { $0.0 }
            frames = ExtraGeometry.tidy(count: list.count, in: bounds, gap: gap)
        case "reveal-desktop-edge":
            let reduced = bounds.insetBy(dx: min(80, bounds.width / 8), dy: min(80, bounds.height / 8))
            let homes = list.map(\.frame)
            frames = homes.map { ExtraGeometry.inside($0, reduced, shrink: true) }
            apply(Array(zip(list, frames)))
            desktop = zip(list, homes).map { ($0.0, $0.1, $0.0.frame) }
            return true
        default: break
        }
        apply(Array(zip(list, frames)))
        return true
    }

    private func restoreDesktop() {
        for item in desktop where item.window.frame.isNear(item.placed) {
            item.window.setFrame(item.home)
        }
        desktop.removeAll()
    }

    private func apply(_ moves: [(AccessibilityElement, CGRect)]) {
        let valid = moves.filter { $0.1.isValidWindowFrame }
        PaneHistory.shared.capture(valid.map { $0.0 })
        for (window, target) in valid.reversed() {
            WindowAnimator.shared.cancel(for: window)
            let frame = window.frame
            guard frame.isValidWindowFrame else { continue }
            if let id = window.getWindowId() {
                AppDelegate.windowHistory.restoreRects[id] = frame
                AppDelegate.windowHistory.lastRectangleActions.removeValue(forKey: id)
            }
            if window.isResizable() {
                window.setImmediateFrame(target, from: frame, sizeFirst: true)
            } else {
                let origin = CGPoint(x: target.midX - frame.width / 2, y: target.midY - frame.height / 2)
                let screen = ScreenDetection().screenContaining(target, screens: NSScreen.screens)
                let proposed = CGRect(origin: origin, size: frame.size)
                let placed = ExtraGeometry.inside(proposed, screen?.visibleFrame.screenFlipped ?? target)
                window.axElement.setValue(.position, placed.origin)
            }
        }
    }
}
