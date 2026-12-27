import Foundation

struct AppearanceProfile: Identifiable, Codable, Equatable {
    enum Template: String, Codable, CaseIterable {
        case work, relax, gaming, energy

        var title: String {
            switch self {
            case .work: return paneText("Work", "Работа")
            case .relax: return paneText("Relax", "Отдых")
            case .gaming: return paneText("Gaming", "Игры")
            case .energy: return paneText("Energy saver", "Энергосбережение")
            }
        }

        var icon: String {
            switch self {
            case .work: return "briefcase"
            case .relax: return "moon.stars"
            case .gaming: return "gamecontroller"
            case .energy: return "leaf"
            }
        }

        func makeProfile() -> AppearanceProfile {
            // Stable IDs keep locally recorded shortcuts bound across launches, even
            // when no other edits have caused a profile file to be written yet.
            let code: UInt8 = switch self { case .work: 1; case .relax: 2; case .gaming: 3; case .energy: 4 }
            let id = UUID(uuid: (0x50, 0x41, 0x4e, 0x45, 0x4f, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, code))
            var profile = AppearanceProfile(id: id, template: self)
            switch self {
            case .work:
                profile.wallpaper = .silk
                profile.system = [.hide: try? SavedSetting(false), .recent: try? SavedSetting(false),
                                  .pathBar: try? SavedSetting(true)].compactMapValues { $0 }
            case .relax:
                profile.wallpaper = .fireflies
                profile.system = [.hide: try? SavedSetting(true), .recent: try? SavedSetting(false)].compactMapValues { $0 }
            case .gaming:
                profile.wallpaper = .billiards
                profile.system = [.hide: try? SavedSetting(true), .zoom: try? SavedSetting(false)].compactMapValues { $0 }
            case .energy:
                profile.wallpaper = .pause
            }
            return profile
        }
    }

    enum Wallpaper: String, Codable, CaseIterable {
        case unchanged, pause, snapshot
        case orbits = "Orbits", silk = "Silk", fireflies = "Fireflies", billiards = "Billiards"

        var title: String {
            switch self {
            case .unchanged: return paneText("Leave unchanged", "Не менять")
            case .pause: return paneText("Pause all", "Приостановить все")
            case .snapshot: return paneText("Saved display settings", "Сохранённые настройки дисплеев")
            case .orbits: return paneText("Binary dawn", "Двойной рассвет")
            case .silk: return paneText("Tidal silk", "Шёлковые волны")
            case .fireflies: return paneText("After dusk", "После заката")
            case .billiards: return paneText("Kinetic pool", "Кинетика")
            }
        }
    }

    var id = UUID()
    var template: Template?
    var name = ""
    var wallpaper = Wallpaper.unchanged
    var captured: Data?
    var system: DesktopPreset = [:]
    var includeSystem = true
    var layoutID: UUID?
    var dailyMinute: Int?
    var connectedDisplay: String?
    var allowAutomaticSystem = false

    var title: String { template?.title ?? name }
    var shortcutKey: String { "paneCmd_appearance_" + id.uuidString }
    var automated: Bool { dailyMinute != nil || connectedDisplay != nil }

    func systemValues(automatic: Bool) -> DesktopPreset {
        guard includeSystem, !automatic || allowAutomaticSystem else { return [:] }
        return system.filter { $0.key.available }
    }

    var valid: Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 80,
              (0..<1440).contains(dailyMinute ?? 0), (connectedDisplay?.utf8.count ?? 0) <= 256,
              wallpaper != .snapshot || captured != nil else { return false }
        if let captured, (try? WallpaperLibrary.decode(captured)) == nil { return false }
        return system.allSatisfy { option, value in
            guard (value.bytes?.count ?? 0) <= 4096, let raw = try? value.decode() else { return false }
            return !option.available || option.accepts(raw)
        }
    }

    // Only the active wallpaper sources belong in a profile, not unrelated library paths.
    static func snapshot(_ library: WallpaperLibrary) throws -> Data {
        var copy = library
        let ids = Set(library.targets.flatMap(\.playlist))
        copy.items.removeAll(where: { !ids.contains($0.id) })
        guard copy.valid else { throw WallpaperError.invalidSettings }
        return try JSONEncoder().encode(copy)
    }

    private struct File: Codable {
        var version = 1
        let profile: AppearanceProfile
    }

    func exported() throws -> Data {
        var copy = self
        copy.name = title
        copy.template = nil
        return try JSONEncoder().encode(File(profile: copy))
    }

    static func imported(_ data: Data, local: WallpaperLibrary) throws -> AppearanceProfile {
        guard data.count <= 12 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let file = try JSONDecoder().decode(File.self, from: data)
        var profile = file.profile
        guard file.version == 1, profile.valid else { throw CocoaError(.coderReadCorrupt) }
        profile.id = UUID()
        profile.name = profile.title
        profile.template = nil
        profile.layoutID = nil
        profile.dailyMinute = nil
        profile.connectedDisplay = nil
        profile.allowAutomaticSystem = false
        profile.includeSystem = false
        if let data = profile.captured {
            var capture = try WallpaperLibrary.decode(data)
            // Resolve every reference to an existing local item. Imported names or
            // UUIDs must never override unrelated files, scripts or favorites.
            var mapping = [UUID: UUID]()
            capture.items = try capture.items.map { source in
                guard var match = local.items.first(where: { $0.kind == source.kind && $0.path == source.path && $0.example == source.example })
                else { throw CocoaError(.fileNoSuchFile) }
                mapping[source.id] = match.id
                match.settings = source.settings
                return match
            }
            for index in capture.targets.indices {
                capture.targets[index].playlist = capture.targets[index].playlist.compactMap { mapping[$0] }
            }
            profile.captured = try snapshot(capture)
        }
        return profile
    }
}

/// Minute precision is intentional: firing is edge-triggered, never on import or startup.
struct ProfileSchedule {
    private var previousMinute: Date?
    private var days = [UUID: Date]()

    mutating func due(at date: Date, profiles: [AppearanceProfile], calendar: Calendar = .current) -> AppearanceProfile? {
        defer { previousMinute = date }
        guard let previousMinute, !calendar.isDate(previousMinute, equalTo: date, toGranularity: .minute) else { return nil }
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let day = calendar.startOfDay(for: date)
        guard let match = profiles.first(where: { $0.dailyMinute == minute && days[$0.id] != day }) else { return nil }
        days[match.id] = day
        return match
    }

    static func connected(_ added: Set<String>, profiles: [AppearanceProfile]) -> AppearanceProfile? {
        guard !added.isEmpty else { return nil }
        return profiles.first(where: { profile in profile.connectedDisplay.map(added.contains) == true })
            ?? profiles.first(where: { $0.connectedDisplay == "*" })
    }
}
