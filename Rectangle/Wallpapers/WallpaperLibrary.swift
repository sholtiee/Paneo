import AppKit

enum WallpaperKind: String, Codable {
    case video, gif, scene

    var title: String {
        switch self {
        case .video: return paneText("Video", "Видео")
        case .gif: return "GIF"
        case .scene: return paneText("Scene", "Сцена")
        }
    }
}

enum WallpaperFit: String, Codable, CaseIterable {
    case fill, fit, stretch

    var title: String {
        switch self {
        case .fill: return paneText("Fill", "Заполнить")
        case .fit: return paneText("Fit", "Вписать")
        case .stretch: return paneText("Stretch", "Растянуть")
        }
    }
}

struct WallpaperSettings: Codable, Equatable {
    var fit = WallpaperFit.fill
    var speed = 1.0, volume = 0.0
    // Nil keeps old profile snapshots centered. Position is normalized from the top left.
    var alignmentX: Double?, alignmentY: Double?
    var position: CGPoint { CGPoint(x: alignmentX ?? 0.5, y: alignmentY ?? 0.5) }
    var duckAudio = true, loop = true
    var start = 0.0, end = 0.0
    var brightness = 0.0, contrast = 1.0, saturation = 1.0, dim = 0.0, blur = 0.0
    var fps = 30, resolution = 0
    var cursor = true
    var parameters: [String: SceneValue] = [:]

    static let rates = [0, 15, 24, 30, 60]
    static let resolutions = [0, 720, 1080, 1440, 2160]

    var valid: Bool {
        (0.25...4).contains(speed) && (0...1).contains(volume)
            && (0...1).contains(position.x) && (0...1).contains(position.y)
            && (0...604800).contains(start) && (end == 0 || (start < end && end <= 604800))
            && (-1...1).contains(brightness) && (0...2).contains(contrast)
            && (0...2).contains(saturation) && (0...1).contains(dim) && (0...40).contains(blur)
            && Self.rates.contains(fps) && Self.resolutions.contains(resolution) && parameters.count <= 32
    }
}

struct WallpaperItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: WallpaperKind
    var path: String
    var example = false
    var name: String
    var nameRu: String?
    var favorite = false
    var settings = WallpaperSettings()

    var title: String { paneText(name, nameRu ?? name) }
    var url: URL {
        if example { return Self.examples.appendingPathComponent(path, isDirectory: true) }
        return URL(fileURLWithPath: path)
    }

    static var resources: URL { (Bundle.main.resourceURL ?? Bundle.main.bundleURL).appendingPathComponent("Scenes") }
    static var examples: URL { resources.appendingPathComponent("Examples") }

    static func load(_ url: URL, bundled: Bool = false) throws -> Self {
        guard url.isFileURL else { throw WallpaperError.unsupported }
        let location = url.standardizedFileURL
        let type = try location.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
        if type.isDirectory == true {
            let manifest = try ScenePackage(location).manifest
            return Self(kind: .scene, path: bundled ? location.lastPathComponent : location.path,
                        example: bundled, name: manifest.name, nameRu: manifest.nameRu)
        }
        guard type.isRegularFile == true else { throw WallpaperError.unsupported }
        let kind: WallpaperKind
        switch location.pathExtension.lowercased() {
        case "gif": kind = .gif
        case "mov", "m4v", "mp4", "mpg", "mpeg", "avi", "webm", "mkv": kind = .video
        default: throw WallpaperError.unsupported
        }
        return Self(kind: kind, path: location.path, name: location.deletingPathExtension().lastPathComponent)
    }
}

enum WallpaperMode: String, Codable {
    case individual, mirror, panorama
}

struct WallpaperTarget: Identifiable, Codable, Equatable {
    var id = UUID()
    var displays: [String]
    var mode: WallpaperMode = .individual
    var playlist: [UUID]
    var shuffle = false
    var interval = 300.0
    var transition = 0.6

    func next(after current: UUID) -> UUID? {
        guard playlist.count > 1, let index = playlist.firstIndex(of: current) else { return nil }
        if shuffle { return playlist.filter { $0 != current }.randomElement() }
        return playlist[(index + 1) % playlist.count]
    }
}

struct WallpaperPolicy: Codable, Equatable {
    var pauseFullscreen = true
    var pauseBattery = false
    var pauseLowPower = true
}

struct WallpaperLibrary: Codable, Equatable {
    var items = [WallpaperItem]()
    var targets = [WallpaperTarget]()
    var policy = WallpaperPolicy()
    var paused = false

    mutating func addExamples() {
        let root = WallpaperItem.examples
        let contents = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        for url in (contents ?? []).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if !items.contains(where: { $0.example && $0.path == url.lastPathComponent }),
               let item = try? WallpaperItem.load(url, bundled: true) { items.append(item) }
        }
    }

    mutating func clear(displays: [String]) {
        for index in targets.indices {
            targets[index].displays.removeAll(where: displays.contains)
        }
        targets.removeAll(where: { $0.displays.isEmpty })
    }

    mutating func assign(_ target: WallpaperTarget) {
        clear(displays: target.displays)
        targets.append(target)
    }

    var valid: Bool {
        let ids = Set(items.map(\.id))
        let displays = targets.flatMap(\.displays)
        return ids.count == items.count && items.count <= 2048
            && Set(targets.map(\.id)).count == targets.count && displays.count <= 64
            && Set(displays).count == displays.count && !displays.contains(where: \.isEmpty)
            && items.allSatisfy {
                !$0.name.isEmpty && $0.settings.valid &&
                ($0.example ? $0.kind == .scene && !$0.path.contains("/") && !$0.path.hasPrefix(".")
                            : $0.path.hasPrefix("/") && !$0.path.hasPrefix("//"))
            }
            && targets.allSatisfy {
                !$0.displays.isEmpty && ($0.mode != .individual || $0.displays.count == 1)
                    && !$0.playlist.isEmpty && Set($0.playlist).count == $0.playlist.count
                    && Set($0.playlist).isSubset(of: ids)
                    && (5...86400).contains($0.interval) && (0...4).contains($0.transition)
            }
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 8 * 1024 * 1024 else { throw WallpaperError.invalidSettings }
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.valid else { throw WallpaperError.invalidSettings }
        return value
    }
}

enum WallpaperError: LocalizedError {
    case unsupported, invalidSettings, invalidPackage, invalidFrame, missingDisplay, invalidMedia, invalidTrim, timedOut

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return paneText("Choose a local movie, GIF or scene package.", "Выберите локальное видео, GIF или пакет сцены.")
        case .invalidSettings:
            return paneText("Check the wallpaper settings and playlist.", "Проверьте параметры обоев и плейлист.")
        case .invalidPackage:
            return paneText("Check manifest.json, scene.js and preview.png in the package root.",
                            "Проверьте manifest.json, scene.js и preview.png в корне пакета.")
        case .invalidFrame:
            return paneText("The scene returned invalid drawing commands.", "Сцена вернула неверные команды рисования.")
        case .missingDisplay:
            return paneText("Connect the selected display to continue.", "Подключите выбранный дисплей.")
        case .invalidMedia:
            return paneText("Cannot play this file. Check its format or codec.", "Не удаётся воспроизвести файл. Проверьте формат или кодек.")
        case .invalidTrim:
            return paneText("The selected start must be before the end of the clip.", "Начало должно быть раньше конца клипа.")
        case .timedOut:
            return paneText("No frame received. Reload the wallpaper.", "Нет ответа от проигрывателя. Перезагрузите обои.")
        }
    }
}
