import AppKit

enum GestureTask: CaseIterable {
    case radial, quick, move, resize
}

struct GestureTrigger: Codable, Hashable {
    // One-based button numbers as shown to the user. Zero means modifiers only.
    var enabled = false
    var modifiers: UInt
    var button = 0

    init(_ flags: NSEvent.ModifierFlags, button: Int = 0) {
        modifiers = flags.rawValue
        self.button = button
    }

    var isValid: Bool { modifiers != 0 || button >= 3 }

    func matches(_ flags: NSEvent.ModifierFlags, button: Int) -> Bool {
        enabled && isValid && self.button == button && modifiers == flags.gestureKeys.rawValue
    }
}

extension NSEvent.ModifierFlags {
    var gestureKeys: Self { intersection([.shift, .command, .control, .option]) }
}

/// Explicitly opt commands in. Menu additions never become executable from
/// imported gesture preferences merely because they have a command ID.
enum GestureCommandGroup: CaseIterable {
    case snap, fill, move, sizes, displays, stash, arrange, controls

    var title: String {
        switch self {
        case .snap: return paneText("Snap to edge", "Прижать к краю")
        case .fill: return paneText("Fill available space", "Заполнить свободное место")
        case .move: return paneText("Nudge and Win arrows", "Сдвиг и стрелки Win")
        case .sizes: return paneText("Fifths and more sizes", "Пятые доли и другие размеры")
        case .displays: return paneText("Displays and Spaces", "Экраны и рабочие столы")
        case .stash: return paneText("Stash", "Скрытие окон")
        case .arrange: return paneText("Multiple windows", "Несколько окон")
        case .controls: return paneText("Window controls", "Управление окном")
        }
    }

    var ids: [String] {
        let edges = ["left", "right", "up", "down"]
        let corners = ["top-left", "top-right", "bottom-left", "bottom-right"]
        switch self {
        case .snap: return (edges + corners).map { "snap-" + $0 }
        case .fill: return (["left", "right"] + corners).map { "fill-" + $0 }
        case .move: return edges.map { "nudge-" + $0 } + edges.map { "win-" + $0 }
        case .sizes: return ["first-fifth", "second-fifth", "third-fifth", "fourth-fifth", "last-fifth",
                             "first-sixth", "last-sixth", "upper-center", "maximize-width", "reasonable-size"]
        case .displays: return ["next-display-centered", "prev-display-centered", "next-display-ratio",
                                "prev-display-ratio", "next-space", "prev-space"]
        case .stash:
            return edges.map { "stash-" + $0 } + ["unstash", "unstash-all", "cycle-stashed"]
                + edges.map { "unstash-" + $0 } + edges.map { "cycle-" + $0 + "-stash" }
        case .arrange: return ["tile1x2", "tile2x1", "left-and-quarters", "right-and-quarters", "tile2x2",
                               "tile1x3", "tile1x4", "tile2x3", "cascade-all", "cascade-active-app",
                               "app-left-half", "app-right-half", "app-next-display", "app-prev-display", "tidy"]
        case .controls: return ["fullscreen", "minimize", "undo", "redo", "recover"]
        }
    }

    static let allowed = Set(allCases.flatMap(\.ids))
    @MainActor static let catalog = Dictionary(uniqueKeysWithValues:
        PaneCommands.shared.all.filter { allowed.contains($0.id) }.map { ($0.id, $0) })
}

enum GestureAction: Codable, Hashable {
    case window(WindowAction)
    case custom(UUID)
    case layout(UUID)
    case command(String)
    case disabled

    func layout(in archive: WorkspaceArchive) -> WorkspaceProfile? {
        guard case .layout(let id) = self,
              let item = archive.profiles.first(where: { $0.id == id && $0.kind == .layout }),
              !item.hideOthers else { return nil }
        // The layout dispatcher ultimately resolves names. Reject an ambiguous
        // imported name instead of applying another layout's settings.
        guard archive.profiles.first(where: {
            $0.kind == .layout && $0.name.caseInsensitiveCompare(item.name) == .orderedSame
        })?.id == id else { return nil }
        return item
    }

    @MainActor var paneCommand: PaneCommand? {
        switch self {
        case .command(let id): return GestureCommandGroup.catalog[id]
        case .layout:
            guard let item = layout(in: WorkspaceStore.shared.archive) else { return nil }
            return PaneCommands.shared.extended.first { $0.stableID == "layout:" + item.id.uuidString }
        default: return nil
        }
    }

    func customName(in archive: WorkspaceArchive) -> String? {
        guard case .custom(let id) = self else { return nil }
        return archive.profiles.first { $0.id == id && $0.kind == .custom }?.name
    }

    @MainActor var title: String {
        switch self {
        case .window(let action): return action.displayName ?? action.name
        case .custom:
            return customName(in: WorkspaceStore.shared.archive) ?? paneText("Missing position", "Позиция удалена")
        case .layout: return layout(in: WorkspaceStore.shared.archive)?.name ?? paneText("Layout unavailable", "Раскладка недоступна")
        case .command: return paneCommand?.title ?? paneText("Command unavailable", "Команда недоступна")
        case .disabled: return paneText("None", "Нет")
        }
    }

    static let placements: [WindowAction] = WindowAction.active.filter {
        $0.isDragSnappable && $0.classification != .size
    }

    static let quickExtras: [WindowAction] = [.previousDisplay, .nextDisplay, .restore,
        .larger, .smaller, .largerWidth, .smallerWidth, .largerHeight, .smallerHeight,
        .moveUp, .moveLeft, .moveDown, .moveRight]
}

enum ThrowDirection: Int, CaseIterable {
    case right, upperRight, up, upperLeft, left, lowerLeft, down, lowerRight

    var arrow: String { ["→", "↗", "↑", "↖", "←", "↙", "↓", "↘"][rawValue] }

    // AX and CGEvent coordinates grow downwards. Directions increase counterclockwise.
    static func sector(_ delta: CGPoint, minimum: CGFloat, cardinalOnly: Bool = false) -> Self? {
        guard delta.x.isFinite, delta.y.isFinite, hypot(delta.x, delta.y) >= max(minimum, 1) else { return nil }
        let stride = cardinalOnly ? 2 : 1
        let angle = atan2(-delta.y, delta.x)
        let sector = Int((angle * 4 / (.pi * CGFloat(stride))).rounded()) * stride
        return Self(rawValue: (sector + 8) % 8)
    }
}

enum SnapPanelLocation: String, Codable, CaseIterable {
    case above, below, left, right, topEdge, bottomEdge, leftEdge, rightEdge, topLeft, topRight, bottomLeft, bottomRight

    var title: String {
        switch self {
        case .above: return paneText("Above pointer", "Над курсором")
        case .below: return paneText("Below pointer", "Под курсором")
        case .left: return paneText("Left of pointer", "Слева от курсора")
        case .right: return paneText("Right of pointer", "Справа от курсора")
        case .topEdge: return paneText("Top edge", "Верхний край")
        case .bottomEdge: return paneText("Bottom edge", "Нижний край")
        case .leftEdge: return paneText("Left edge", "Левый край")
        case .rightEdge: return paneText("Right edge", "Правый край")
        case .topLeft: return paneText("Top left", "Слева вверху")
        case .topRight: return paneText("Top right", "Справа вверху")
        case .bottomLeft: return paneText("Bottom left", "Слева внизу")
        case .bottomRight: return paneText("Bottom right", "Справа внизу")
        }
    }

    // AppKit coordinates. The panel remains anchored when the pointer moves toward it.
    func frame(around cursor: CGPoint, in visible: CGRect, count: Int) -> CGRect {
        let vertical = [.left, .right, .leftEdge, .rightEdge].contains(self)
        let length = CGFloat(count) * 44 + 12
        let w = min(visible.width, vertical ? 56 : length)
        let h = min(visible.height, vertical ? length : 56)
        let x1 = visible.minX, x2 = visible.maxX - w
        let y1 = visible.minY, y2 = visible.maxY - h
        let inset: CGFloat = 32
        var x = cursor.x - w / 2, y = cursor.y - h / 2
        switch self {
        case .above: y = cursor.y + inset + h <= visible.maxY ? cursor.y + inset : cursor.y - h - inset
        case .below: y = cursor.y - h - inset >= y1 ? cursor.y - h - inset : cursor.y + inset
        case .left: x = cursor.x - w - inset >= x1 ? cursor.x - w - inset : cursor.x + inset
        case .right: x = cursor.x + inset + w <= visible.maxX ? cursor.x + inset : cursor.x - w - inset
        case .topEdge: x = visible.midX - w / 2; y = y2 - inset
        case .bottomEdge: x = visible.midX - w / 2; y = y1 + inset
        case .leftEdge: x = x1 + inset; y = visible.midY - h / 2
        case .rightEdge: x = x2 - inset; y = visible.midY - h / 2
        case .topLeft: x = x1 + inset; y = y2 - inset
        case .topRight: x = x2 - inset; y = y2 - inset
        case .bottomLeft: x = x1 + inset; y = y1 + inset
        case .bottomRight: x = x2 - inset; y = y1 + inset
        }
        return CGRect(x: min(x2, max(x1, x)), y: min(y2, max(y1, y)), width: w, height: h)
    }

    static func cells(in frame: CGRect, count: Int) -> [CGRect] {
        guard count > 0 else { return [] }
        let bounds = frame.insetBy(dx: 6, dy: 6)
        let vertical = bounds.height > bounds.width
        let w = bounds.width / CGFloat(vertical ? 1 : count)
        let h = bounds.height / CGFloat(vertical ? count : 1)
        return (0..<count).map { index in
            let x = vertical ? bounds.minX : bounds.minX + CGFloat(index) * w
            let y = vertical ? bounds.maxY - CGFloat(index + 1) * h : bounds.minY
            return CGRect(x: x, y: y, width: w, height: h)
        }
    }
}

struct GestureOptions: Codable, Equatable {
    var radial = GestureTrigger([.control, .command])
    var move = GestureTrigger([.control, .option])
    var resize = GestureTrigger([.control, .option, .shift])
    var quick = GestureTrigger(.control)
    var trackpad = GestureTrigger([.option, .command])
    var nearestCorner = true
    var keepPinnedEdges = false
    var centeredResize = false
    var longEnabled = false
    var safeDistance = 32.0
    var longDistance = 220.0
    var showReticle = true
    var normalActions: [GestureAction] = [.rightHalf, .topRight, .maximize, .topLeft, .leftHalf,
                                          .bottomLeft, .bottomHalf, .bottomRight].map(GestureAction.window)
    var longActions: [GestureAction] = [.lastTwoThirds, .topRightSixth, .almostMaximize, .topLeftSixth,
                                        .firstTwoThirds, .bottomLeftSixth, .centerThird, .bottomRightSixth].map(GestureAction.window)
    var quickActions: [GestureAction] = [.rightHalf, .maximize, .leftHalf, .bottomHalf].map(GestureAction.window)

    var panelEnabled = false
    var panelPlacement: SnapPanelLocation = .above
    var panelActions: [GestureAction] = [.leftHalf, .centerThird, .maximize, .rightHalf].map(GestureAction.window)
    var targetsEnabled = false
    var targets: [UUID] = []
    var dragModifiers = NSEvent.ModifierFlags.shift.rawValue
    var invertDragModifiers = false

    /// Convert the original name-based settings once. A missing position must
    /// stay unassigned even if a future profile happens to reuse the name.
    static func migrateNames(_ data: Data, in archive: WorkspaceArchive) throws -> Self {
        guard var old = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        let custom = archive.profiles.filter { $0.kind == .custom }
        func resolve(_ name: String) -> String? {
            custom.first { $0.name == name }?.id.uuidString
        }
        if let targets = old["targets"] as? [String] {
            old["targets"] = targets.compactMap(resolve)
        }
        for key in ["normalActions", "longActions", "quickActions", "panelActions"] {
            guard var actions = old[key] as? [[String: Any]] else { continue }
            for index in actions.indices {
                guard let payload = actions[index]["custom"] as? [String: String], let name = payload["_0"] else { continue }
                if let id = resolve(name) { actions[index] = ["custom": ["_0": id]] }
                else { actions[index] = ["disabled": [String: String]()] }
            }
            old[key] = actions
        }
        return try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: old))
    }

    var dragEnabled: Bool { panelEnabled || (targetsEnabled && !targets.isEmpty) }
    var anyEnabled: Bool { dragEnabled || trackpad.enabled || bindings.contains { $0.1.enabled } }
    var bindings: [(GestureTask, GestureTrigger)] { [(.radial, radial), (.move, move), (.resize, resize), (.quick, quick)] }
    var hasConflict: Bool {
        let active = bindings.map(\.1).filter(\.enabled)
        return active.contains { trigger in active.filter { $0 == trigger }.count > 1 }
    }

    func task(for flags: NSEvent.ModifierFlags, button: Int = 0) -> GestureTask? {
        // A conflict must not silently steal a click or run the first configured action.
        let matches = bindings.filter { $0.1.matches(flags, button: button) }
        return matches.count == 1 ? matches.first?.0 : nil
    }

    func excluding(_ shortcuts: Set<GestureTrigger>) -> Self {
        var result = self
        if shortcuts.contains(radial) { result.radial.enabled = false }
        if shortcuts.contains(move) { result.move.enabled = false }
        if shortcuts.contains(resize) { result.resize.enabled = false }
        if shortcuts.contains(quick) { result.quick.enabled = false }
        return result
    }

    func acceptsDrag(_ flags: NSEvent.ModifierFlags) -> Bool {
        guard dragEnabled else { return false }
        let pressed = flags.gestureKeys.rawValue & dragModifiers == dragModifiers
        return dragModifiers == 0 || pressed != invertDragModifiers
    }

    func selection(delta: CGPoint, quick: Bool = false) -> (ThrowDirection, GestureAction, Bool)? {
        guard let direction = ThrowDirection.sector(delta, minimum: quick ? 18 : safeDistance, cardinalOnly: quick) else { return nil }
        let long = !quick && longEnabled && hypot(delta.x, delta.y) >= longDistance
        let actions = quick ? quickActions : (long ? longActions : normalActions)
        let index = direction.rawValue / (quick ? 2 : 1)
        guard actions.indices.contains(index), actions[index] != .disabled else { return nil }
        return (direction, actions[index], long)
    }
}
