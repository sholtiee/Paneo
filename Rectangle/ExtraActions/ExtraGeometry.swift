import CoreGraphics

enum PaneSide: String, CaseIterable, Codable {
    case left, right, up, down

    var horizontal: Bool { self == .left || self == .right }

    var opposite: Self {
        switch self {
        case .left: return .right
        case .right: return .left
        case .up: return .down
        case .down: return .up
        }
    }

    func nudge(_ frame: CGRect, by step: CGFloat) -> CGRect {
        let amount = (self == .left || self == .up) ? -step : step
        return frame.offsetBy(dx: horizontal ? amount : 0, dy: horizontal ? 0 : amount)
    }
}

/// All geometry, including the direction of y, is in Accessibility coordinates.
enum ExtraGeometry {
    static func inside(_ frame: CGRect, _ bounds: CGRect, shrink: Bool = false) -> CGRect {
        var result = frame
        if shrink {
            result.size.width = min(frame.width, bounds.width)
            result.size.height = min(frame.height, bounds.height)
        }
        result.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - result.width))
        result.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - result.height))
        return result
    }

    static func centered(_ size: CGSize, in bounds: CGRect) -> CGRect {
        let frame = CGRect(x: (bounds.midX - size.width / 2).rounded(),
                           y: (bounds.midY - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        return inside(frame, bounds, shrink: true)
    }

    /// Compute shared boundaries once, including on odd-sized screens.
    static func cell(_ bounds: CGRect, columns: Int, rows: Int, index: Int, gap: CGFloat = 0) -> CGRect {
        func interval(_ index: Int, _ count: Int, _ length: CGFloat) -> (CGFloat, CGFloat) {
            let start = (CGFloat(index) * (length + gap) / CGFloat(count)).rounded(.down)
            let end = (CGFloat(index + 1) * (length + gap) / CGFloat(count)).rounded(.down) - gap
            return (start, max(1, end - start))
        }
        let (x, width) = interval(index % columns, columns, bounds.width)
        let (y, height) = interval(index / columns, rows, bounds.height)
        return CGRect(x: bounds.minX + x, y: bounds.minY + y, width: width, height: height)
    }

    static func slice(_ bounds: CGRect, index: Int, count: Int, gap: CGFloat) -> CGRect {
        bounds.width >= bounds.height
            ? cell(bounds, columns: count, rows: 1, index: index, gap: gap)
            : cell(bounds, columns: 1, rows: count, index: index, gap: gap)
    }

    static func tile(_ id: String, in bounds: CGRect, gap: CGFloat) -> [CGRect] {
        let dimensions: (Int, Int)
        switch id {
        case "tile1x2": dimensions = (2, 1)
        case "tile2x1": dimensions = (1, 2)
        case "tile2x2": dimensions = (2, 2)
        case "tile1x3": dimensions = (3, 1)
        case "tile1x4": dimensions = (4, 1)
        case "tile2x3": dimensions = (3, 2)
        case "left-and-quarters", "right-and-quarters":
            let left = id == "left-and-quarters"
            let main = cell(bounds, columns: 2, rows: 1, index: left ? 0 : 1, gap: gap)
            let side = cell(bounds, columns: 2, rows: 1, index: left ? 1 : 0, gap: gap)
            return [main] + (0..<2).map { cell(side, columns: 1, rows: 2, index: $0, gap: gap) }
        default: return []
        }
        let (columns, rows) = dimensions
        return (0..<(columns * rows)).map {
            cell(bounds, columns: columns, rows: rows, index: $0, gap: gap)
        }
    }

    /// Tidy uses all available space even when the last row is incomplete.
    static func tidy(count: Int, in bounds: CGRect, gap: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let ratio = max(0.5, min(2, bounds.width / max(1, bounds.height)))
        let rows = max(1, Int((CGFloat(count) / ratio).squareRoot().rounded()))
        return (0..<rows).flatMap { row -> [CGRect] in
            let band = cell(bounds, columns: 1, rows: rows, index: row, gap: gap)
            let columns = count / rows + (row < count % rows ? 1 : 0)
            return (0..<columns).map { cell(band, columns: columns, rows: 1, index: $0, gap: gap) }
        }
    }

    static func snap(_ id: String, window: CGRect, bounds: CGRect) -> CGRect {
        var target = window
        if id.hasSuffix("-left") { target.origin.x = bounds.minX }
        if id.hasSuffix("-right") { target.origin.x = bounds.maxX - window.width }
        if id.contains("-top-") || id.hasSuffix("-up") { target.origin.y = bounds.minY }
        if id.contains("-bottom-") || id.hasSuffix("-down") { target.origin.y = bounds.maxY - window.height }
        return inside(target, bounds)
    }

    /// Look for the largest unobstructed rectangle anchored to the requested corner.
    /// For an entire side, keep the full height. Ignore windows already covering
    /// the anchor (commonly a maximized background window).
    static func fill(_ id: String, bounds: CGRect, blockers: [CGRect], gap: CGFloat) -> CGRect {
        let right = id.hasSuffix("-right")
        let bottom = id.contains("-bottom-")
        let corner = bottom || id.contains("-top-")
        let limits: [CGPoint] = blockers.compactMap { frame in
            let rect = frame.intersection(bounds)
            guard !rect.isEmpty else { return nil }
            let dx = max(0, (right ? bounds.maxX - rect.maxX : rect.minX - bounds.minX) - gap)
            let dy = max(0, (bottom ? bounds.maxY - rect.maxY : rect.minY - bounds.minY) - gap)
            guard dx > 1 || (corner && dy > 1) else { return nil }
            return CGPoint(x: dx, y: dy)
        }
        let widths = limits.map(\.x) + [bounds.width]
        var best = CGSize.zero
        for width in widths where width > 1 {
            let height = limits.reduce(bounds.height) { current, limit in
                limit.x < width ? min(current, corner ? limit.y : 0) : current
            }
            if width * height > best.width * best.height { best = CGSize(width: width, height: height) }
        }
        if best == .zero { best = bounds.size }
        return CGRect(x: right ? bounds.maxX - best.width : bounds.minX,
                      y: bottom ? bounds.maxY - best.height : bounds.minY,
                      width: best.width, height: best.height)
    }

    static func stashed(_ source: CGRect, at side: PaneSide, screen: CGRect, sliver: CGFloat) -> CGRect {
        var target = source
        switch side {
        case .left: target.origin.x = screen.minX - source.width + sliver
        case .right: target.origin.x = screen.maxX - sliver
        case .up: target.origin.y = screen.minY - source.height + sliver
        case .down: target.origin.y = screen.maxY - sliver
        }
        return target
    }

    static func tab(at side: PaneSide, screen: CGRect, index: Int, total: Int, width: CGFloat) -> CGRect {
        let available = (side.horizontal ? screen.height : screen.width) * 0.88
        let pitch = min(max(44, width + 14), available / CGFloat(max(1, total)))
        let offset = pitch * (CGFloat(index) - CGFloat(total) / 2)
        let length = max(1, pitch - 3)
        switch side {
        case .left, .right:
            return CGRect(x: side == .left ? screen.minX : screen.maxX - width,
                          y: screen.midY + offset, width: width, height: length)
        case .up, .down:
            return CGRect(x: screen.midX + offset,
                          y: side == .up ? screen.minY : screen.maxY - width,
                          width: length, height: width)
        }
    }
}

enum PaneArrowState: Equatable {
    case normal, maximized, minimized
    case half(PaneSide)
    case corner(PaneSide, PaneSide)

    func pressing(_ side: PaneSide) -> Self {
        switch self {
        case .normal, .minimized:
            if side.horizontal { return .half(side) }
            return side == .up ? .maximized : .minimized
        case .maximized:
            if side.horizontal { return .half(side) }
            return side == .up ? .maximized : .normal
        case let .half(edge):
            if side.horizontal { return side == edge ? self : .normal }
            return .corner(edge, side)
        case let .corner(x, y):
            if side.horizontal { return side == x ? self : .corner(side, y) }
            return side == y ? (side == .up ? .maximized : .minimized) : .half(x)
        }
    }

    func frame(in bounds: CGRect, normal: CGRect, gap: CGFloat) -> CGRect {
        switch self {
        case .normal, .minimized: return normal
        case .maximized: return bounds
        case .half(let side):
            return ExtraGeometry.cell(bounds, columns: 2, rows: 1, index: side == .left ? 0 : 1, gap: gap)
        case .corner(let x, let y):
            let index = (x == .right ? 1 : 0) + (y == .down ? 2 : 0)
            return ExtraGeometry.cell(bounds, columns: 2, rows: 2, index: index, gap: gap)
        }
    }
}
