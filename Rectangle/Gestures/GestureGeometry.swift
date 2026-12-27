import AppKit

struct GestureResize {
    let source: CGRect
    let minimum: CGSize
    let fromLeft: Bool
    let fromTop: Bool
    let centered: Bool

    init(source: CGRect, minimum: CGSize?, pointer: CGPoint, screen: CGRect, options: GestureOptions) {
        self.source = source
        self.minimum = CGSize(width: min(source.width, max(64, minimum?.width ?? 0)),
                              height: min(source.height, max(40, minimum?.height ?? 0)))

        func leading(_ cursor: CGFloat, _ start: CGFloat, _ end: CGFloat, _ first: CGFloat, _ last: CGFloat) -> Bool {
            let atStart = abs(start - first) <= 2
            let atEnd = abs(end - last) <= 2
            if options.keepPinnedEdges && atStart != atEnd { return atEnd }
            return options.nearestCorner && cursor < (start + end) / 2
        }
        fromLeft = leading(pointer.x, source.minX, source.maxX, screen.minX, screen.maxX)
        fromTop = leading(pointer.y, source.minY, source.maxY, screen.minY, screen.maxY)
        centered = options.centeredResize && abs(source.midX - screen.midX) <= 2 && abs(source.midY - screen.midY) <= 2
    }

    /// Keep the far edge anchored even when the pointer crosses the window's minimum size.
    func frame(delta: CGPoint) -> CGRect {
        let factor: CGFloat = centered ? 2 : 1
        let width = max(minimum.width, source.width + factor * (fromLeft ? -delta.x : delta.x))
        let height = max(minimum.height, source.height + factor * (fromTop ? -delta.y : delta.y))
        let x = centered ? source.midX - width / 2 : (fromLeft ? source.maxX - width : source.minX)
        let y = centered ? source.midY - height / 2 : (fromTop ? source.maxY - height : source.minY)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Both the built-in edge monitor and the gesture tap receive the same mouse-up.
/// The first callback can award the drop to an explicit target. Only the edge
/// monitor may claim an unmarked release. Mouse-up timestamps are monotonic,
/// so a queued callback for an older drop cannot undo a more recent one.
struct GestureDropArbiter {
    enum Observer { case gestures, edges }
    enum Owner { case explicit, edge }
    private var lastClaimed: TimeInterval?

    func alreadyClaimed(_ release: TimeInterval) -> Bool {
        lastClaimed.map { release <= $0 } ?? false
    }

    mutating func claim(_ release: TimeInterval, from observer: Observer, explicit: Bool) -> Owner? {
        guard !alreadyClaimed(release), explicit || observer == .edges else { return nil }
        lastClaimed = release
        return explicit ? .explicit : .edge
    }
}

struct GestureDrop: Equatable {
    let action: GestureAction
    let frame: CGRect
    let preview: CGRect?

    // Custom positions often share a center. Keep each label reachable, including on portrait displays.
    static func placeTarget(over destination: CGRect, visible: CGRect, excluding occupied: [CGRect]) -> CGRect? {
        let area = visible.insetBy(dx: 30, dy: 30)
        let width = min(area.width, 138)
        let height: CGFloat = 38
        guard width >= 60, area.height >= height else { return nil }
        let x = min(area.maxX - width, max(area.minX, destination.midX - width / 2))
        let y = min(area.maxY - height, max(area.minY, destination.midY - height / 2))
        var candidates = [CGRect]()
        for row in 0...Int(area.height / (height + 6)) {
            for col in 0...Int(area.width / (width + 6)) {
                let rect = CGRect(x: area.minX + CGFloat(col) * (width + 6),
                                  y: area.minY + CGFloat(row) * (height + 6),
                                  width: width, height: height)
                if area.contains(rect) { candidates.append(rect) }
            }
        }
        let ideal = CGRect(x: x, y: y, width: width, height: height)
        candidates.insert(ideal, at: 0)
        return candidates.filter { candidate in
            !occupied.contains { candidate.insetBy(dx: -2, dy: -2).intersects($0) }
        }.min { a, b in
            hypot(a.minX - x, a.minY - y) < hypot(b.minX - x, b.minY - y)
        }
    }
}

struct GestureTrail {
    private var points: [(point: CGPoint, time: TimeInterval)] = []

    mutating func record(_ point: CGPoint, time: TimeInterval) {
        points.removeAll { time - $0.time > 0.12 || time < $0.time }
        if let last = points.last, time - last.time < 0.008 { return }
        points.append((point, time))
    }

    /// Include the motion immediately preceding a tap, without using old movement after a pause.
    func origin(at time: TimeInterval, fallback: CGPoint) -> CGPoint {
        points.first { time - $0.time <= 0.12 && time >= $0.time }?.point ?? fallback
    }
}
