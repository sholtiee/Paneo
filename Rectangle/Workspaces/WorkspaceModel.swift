import Foundation

/// All frames here use AX coordinates: positive y points down from the primary display.
struct WorkspaceDisplay: Equatable, Identifiable {
    var id: String
    var name: String
    var frame: CGRect

    static func containing(_ frame: CGRect, in displays: [Self]) -> Self? {
        func area(_ display: Self) -> CGFloat {
            let overlap = frame.intersection(display.frame)
            return overlap.isNull ? 0 : overlap.width * overlap.height
        }
        return displays.max { area($0) < area($1) }
    }

    /// Missing saved monitors fall back to the window's current display.
    static func destination(_ key: String, from source: Self, in displays: [Self]) -> Self {
        guard let index = displays.firstIndex(where: { $0.id == source.id }) else { return source }
        switch key {
        case "next": return displays[(index + 1) % displays.count]
        case "previous": return displays[(index + displays.count - 1) % displays.count]
        case "current": return source
        default:
            if key.hasPrefix("#"), let ordinal = Int(key.dropFirst()), (1...displays.count).contains(ordinal) {
                return displays[ordinal - 1]
            }
            return displays.first { $0.id == key } ?? source
        }
    }
}

enum WorkspaceAnchor: String, Codable, CaseIterable {
    case center, left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight, origin, centerOffset
}

enum WorkspaceStepKind: String, Codable, CaseIterable {
    case place, restore, last
}

struct WorkspaceStep: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind = WorkspaceStepKind.place
    var anchor = WorkspaceAnchor.center
    var x = "", y = "", width = "2/3", height = "80%"
    var destination = "current"
    var displayName = ""

    /// Plain fractions and values up to one are screen-relative. Explicit pt/px
    /// allows storing a genuine one-point inset without accidentally scaling it.
    static func resolve(_ text: String, extent: CGFloat) -> CGFloat? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: " ", with: "")
        let percent = value.hasSuffix("%")
        let points = value.hasSuffix("px") || value.hasSuffix("pt")
        if percent { value.removeLast() }
        if points { value.removeLast(2) }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2, let numerator = Double(parts[0]),
              let denominator = Double(parts.count == 2 ? String(parts[1]) : "1"),
              denominator != 0, denominator.isFinite else { return nil }
        let unit = CGFloat(numerator / denominator)
        guard unit.isFinite, abs(unit) <= 100_000 else { return nil }
        if points { return unit }
        if percent { return unit * extent / 100 }
        return abs(unit) <= 1 ? unit * extent : unit
    }

    var valid: Bool {
        guard kind == .place else { return true }
        return [width, height].allSatisfy { $0.isEmpty || (Self.resolve($0, extent: 100) ?? 0) > 0 }
            && [x, y].allSatisfy { $0.isEmpty || Self.resolve($0, extent: 100) != nil }
    }

    static func capture(frame: CGRect, display: WorkspaceDisplay, relative: Bool) -> Self {
        func string(_ value: CGFloat, _ extent: CGFloat) -> String {
            let number = relative ? value / extent * 100 : value
            return String(format: "%.6g", locale: Locale(identifier: "en_US_POSIX"), Double(number))
                + (relative ? "%" : "pt")
        }
        let bounds = display.frame
        return Self(anchor: .origin, x: string(frame.minX - bounds.minX, bounds.width),
                    y: string(frame.minY - bounds.minY, bounds.height),
                    width: string(frame.width, bounds.width), height: string(frame.height, bounds.height),
                    destination: display.id, displayName: display.name)
    }

    func frame(current: CGRect, in bounds: CGRect) -> CGRect {
        let w = min(bounds.width, max(1, Self.resolve(width, extent: bounds.width) ?? current.width))
        let h = min(bounds.height, max(1, Self.resolve(height, extent: bounds.height) ?? current.height))
        let dx = Self.resolve(x, extent: bounds.width)
        let dy = Self.resolve(y, extent: bounds.height)
        var left = bounds.midX - w / 2, top = bounds.midY - h / 2
        switch anchor {
        case .left, .topLeft, .bottomLeft: left = bounds.minX
        case .right, .topRight, .bottomRight: left = bounds.maxX - w
        case .origin: left = dx.map { bounds.minX + $0 } ?? current.minX
        case .centerOffset: left += dx ?? 0
        default: break
        }
        switch anchor {
        case .top, .topLeft, .topRight: top = bounds.minY
        case .bottom, .bottomLeft, .bottomRight: top = bounds.maxY - h
        case .origin: top = dy.map { bounds.minY + $0 } ?? current.minY
        case .centerOffset: top += dy ?? 0
        default: break
        }
        let l = min(max(left, bounds.minX), bounds.maxX - w)
        let t = min(max(top, bounds.minY), bounds.maxY - h)
        return CGRect(x: l.rounded(), y: t.rounded(), width: (l + w).rounded() - l.rounded(),
                      height: (t + h).rounded() - t.rounded())
    }
}

enum WorkspaceTitleRule: String, Codable, CaseIterable {
    case any, loose, exact, contains, regex
}

struct WorkspaceAlternate: Codable, Equatable, Identifiable {
    var id = UUID()
    var source: String
    var displayName: String
    var step: WorkspaceStep
}

struct WorkspaceEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var bundle = ""
    var appName = ""
    var title = ""
    var rule = WorkspaceTitleRule.any
    var steps = [WorkspaceStep()]
    var alternates: [WorkspaceAlternate] = []

    var valid: Bool {
        guard !steps.isEmpty, steps.first?.kind == .place, steps.allSatisfy(\.valid),
              alternates.allSatisfy({ !$0.source.isEmpty && $0.step.valid }),
              Set(steps.map(\.id)).count == steps.count, Set(alternates.map(\.source)).count == alternates.count,
              Set(alternates.map(\.id)).count == alternates.count else { return false }
        if rule == .any || rule == .loose { return true }
        guard !title.isEmpty else { return false }
        return rule != .regex || (try? NSRegularExpression(pattern: title)) != nil
    }

    func step(at index: Int, source: String) -> WorkspaceStep {
        if index == 0, let alternate = alternates.first(where: { $0.source == source }) {
            return alternate.step
        }
        return steps[index % steps.count]
    }
}

enum WorkspaceTrigger: String, Codable, CaseIterable {
    case manual, connected, disconnected, wake, newWindow
}

struct WorkspaceProfile: Codable, Equatable, Identifiable {
    enum Kind: String, Codable, CaseIterable { case layout, custom }
    var id = UUID()
    var modified = Date()
    var kind: Kind
    var name: String
    var entries: [WorkspaceEntry]
    var trigger = WorkspaceTrigger.manual
    var triggerDisplay = ""
    var triggerDisplayName = ""
    var launch = false
    var raise = false
    var frontmost = false
    var allMatches = false
    var hideOthers = false

    var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (kind != .custom || entries.count == 1)
            && !entries.isEmpty && entries.allSatisfy(\.valid)
            && Set(entries.map(\.id)).count == entries.count
    }

    struct Window {
        var bundle: String
        var title: String
    }

    /// Resolve strong matches first, so an untitled or global fallback cannot
    /// consume the sole window of a later, more specific entry.
    func matches(_ windows: [Window]) -> [Int: Int] {
        var candidates: [(score: Int, window: Int, entry: Int)] = []
        for (i, entry) in entries.enumerated() {
            let pattern = entry.rule == .regex ? try? NSRegularExpression(pattern: entry.title) : nil
            let wanted = entry.title.lowercased()
            for (j, window) in windows.enumerated() where entry.bundle.isEmpty || window.bundle == entry.bundle {
                let found = window.title.lowercased()
                let score: Int
                switch entry.rule {
                case .any: score = 0
                case .exact:
                    guard found == wanted else { continue }
                    score = 6
                case .contains:
                    guard found.contains(wanted) else { continue }
                    score = 4
                case .regex:
                    guard pattern?.firstMatch(in: window.title, range: NSRange(window.title.startIndex..., in: window.title)) != nil else { continue }
                    score = 4
                case .loose:
                    if found == wanted { score = 5 }
                    else if !wanted.isEmpty && !found.isEmpty && (found.contains(wanted) || wanted.contains(found)) { score = 3 }
                    else { score = 1 }
                }
                candidates.append((score * 2 + (entry.bundle.isEmpty ? 0 : 1), j, i))
            }
        }
        candidates.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.entry != $1.entry { return $0.entry < $1.entry }
            return $0.window < $1.window
        }
        var result: [Int: Int] = [:], used = Set<Int>()
        for candidate in candidates where result[candidate.window] == nil && used.insert(candidate.entry).inserted {
            result[candidate.window] = candidate.entry
        }
        if allMatches {
            for candidate in candidates where result[candidate.window] == nil {
                result[candidate.window] = candidate.entry
            }
        }
        return result
    }
}

/// A cycle is valid only for the same window and an unchanged accepted frame.
/// Manual moves or a different command restart at step 1 with a new restore point.
struct WorkspaceCycle {
    var entryID: UUID
    var pid: pid_t
    var index: Int
    var original: CGRect
    var previous: CGRect
    var accepted: CGRect

    static func plan(entry: WorkspaceEntry, pid: pid_t, current: CGRect, source: WorkspaceDisplay,
                     displays: [WorkspaceDisplay], cycle: Self?) -> (target: CGRect, bounds: CGRect, cycle: Self) {
        let continuing = cycle.flatMap { prior -> Self? in
            guard prior.entryID == entry.id, prior.pid == pid, prior.accepted.isNear(current) else { return nil }
            return prior
        }
        let index = ((continuing?.index ?? -1) + 1) % entry.steps.count
        let step = entry.step(at: index, source: source.id)
        let original = continuing?.original ?? current
        let target: CGRect
        let bounds: CGRect
        if step.kind == .place {
            bounds = WorkspaceDisplay.destination(step.destination, from: source, in: displays).frame
            target = step.frame(current: current, in: bounds)
        } else {
            let frame = step.kind == .restore ? original : continuing?.previous ?? original
            bounds = WorkspaceDisplay.containing(frame, in: displays)?.frame ?? source.frame
            target = WorkspaceStep(anchor: .origin, width: "", height: "").frame(current: frame, in: bounds)
        }
        return (target, bounds, Self(entryID: entry.id, pid: pid, index: index, original: original,
                                     previous: current, accepted: target))
    }
}
