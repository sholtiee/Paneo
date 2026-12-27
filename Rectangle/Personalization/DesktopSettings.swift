import AppKit
import Combine

enum DesktopOption: String, Codable, CaseIterable, Identifiable {
    case dockEdge, dockSize, zoom, zoomSize, hide, delay, recent, effect
    case icons, internalDrives, externalDrives, hidden, extensions, pathBar, statusBar, finderView
    case tiling, optionTile, margins, topTiling
    var id: String { rawValue }
    enum Group: String, CaseIterable {
        case dock, finder, windows
        var title: String {
            switch self {
            case .dock: return "Dock"
            case .finder: return paneText("Desktop & Finder", "Рабочий стол и Finder")
            case .windows: return paneText("System window tiling", "Системная привязка окон")
            }
        }
    }
    var group: Group {
        switch self {
        case .dockEdge, .dockSize, .zoom, .zoomSize, .hide, .delay, .recent, .effect: return .dock
        case .tiling, .optionTile, .margins, .topTiling: return .windows
        default: return .finder
        }
    }
    var available: Bool {
        guard group == .windows else { return true }
        if self == .topTiling { if #available(macOS 15.1, *) { return true }; return false }
        if #available(macOS 15, *) { return true }; return false
    }
    var domain: String {
        if self == .extensions { return UserDefaults.globalDomain }
        switch group {
        case .dock: return "com.apple.dock"
        case .finder: return "com.apple.finder"
        case .windows: return "com.apple.WindowManager"
        }
    }
    var key: String {
        switch self {
        case .dockEdge: "orientation"
        case .dockSize: "tilesize"
        case .zoom: "magnification"
        case .zoomSize: "largesize"
        case .hide: "autohide"
        case .delay: "autohide-delay"
        case .recent: "show-recents"
        case .effect: "mineffect"
        case .icons: "CreateDesktop"
        case .internalDrives: "ShowHardDrivesOnDesktop"
        case .externalDrives: "ShowExternalHardDrivesOnDesktop"
        case .hidden: "AppleShowAllFiles"
        case .extensions: "AppleShowAllExtensions"
        case .pathBar: "ShowPathbar"
        case .statusBar: "ShowStatusBar"
        case .finderView: "FXPreferredViewStyle"
        case .tiling: "EnableTilingByEdgeDrag"
        case .optionTile: "EnableTilingOptionAccelerator"
        case .margins: "EnableTiledWindowMargins"
        case .topTiling: "EnableTopTilingByEdgeDrag"
        }
    }
    var name: String {
        switch self {
        case .dockEdge: paneText("Position", "Положение")
        case .dockSize: paneText("Icon size", "Размер значков")
        case .zoom: paneText("Magnification", "Увеличение")
        case .zoomSize: paneText("Magnified size", "Размер при увеличении")
        case .hide: paneText("Automatically hide Dock", "Автоматически скрывать Dock")
        case .delay: paneText("Reveal delay", "Задержка появления")
        case .recent: paneText("Show recent apps", "Показывать недавние приложения")
        case .effect: paneText("Minimize effect", "Эффект сворачивания")
        case .icons: paneText("Show desktop icons", "Показывать значки на рабочем столе")
        case .internalDrives: paneText("Show internal drives", "Показывать внутренние диски")
        case .externalDrives: paneText("Show external drives", "Показывать внешние диски")
        case .hidden: paneText("Show hidden files", "Показывать скрытые файлы")
        case .extensions: paneText("Show all filename extensions", "Показывать все расширения файлов")
        case .pathBar: paneText("Path bar", "Строка пути")
        case .statusBar: paneText("Status bar", "Строка состояния")
        case .finderView: paneText("Default folder view", "Вид папок по умолчанию")
        case .tiling: paneText("Tile by dragging to edges", "Привязка при перетаскивании к краям")
        case .optionTile: paneText("Tile with Option", "Привязка с клавишей Option")
        case .margins: paneText("Margins between tiled windows", "Отступы между окнами")
        case .topTiling: paneText("Fill by dragging to the top", "Заполнять экран у верхнего края")
        }
    }
    var choices: [(String,String)] {
        switch self {
        case .dockEdge: return [("left",paneText("Left","Слева")),("bottom",paneText("Bottom","Снизу")),("right",paneText("Right","Справа"))]
        case .effect: return [("genie",paneText("Genie","Джинн")),("scale",paneText("Scale","Масштаб"))]
        case .finderView: return [("icnv",paneText("Icons","Значки")),("Nlsv",paneText("List","Список")),("clmv",paneText("Columns","Столбцы")),("glyv",paneText("Gallery","Галерея"))]
        default: return []
        }
    }
    var range: ClosedRange<Double>? {
        switch self {
        case .dockSize: return 16...128
        case .zoomSize: return 16...256
        case .delay: return 0...3
        default: return nil
        }
    }
    var fallback: Any {
        switch self {
        case .dockEdge: return "bottom"
        case .dockSize: return 48
        case .zoomSize: return 64
        case .delay: return 0.5
        case .effect: return "genie"
        case .finderView: return "icnv"
        case .icons, .externalDrives, .recent, .tiling, .topTiling, .optionTile, .margins: return true
        default: return false
        }
    }
    func accepts(_ value: Any) -> Bool {
        guard available else { return false }
        if !choices.isEmpty { return choices.contains { $0.0 == value as? String } }
        guard let n = value as? NSNumber else { return false }
        if let range { return range.contains(n.doubleValue) && CFGetTypeID(n) != CFBooleanGetTypeID() }
        return CFGetTypeID(n) == CFBooleanGetTypeID()
    }
}

// Encode actual property list types. In particular, a missing preference is not a false boolean.
struct SavedSetting: Codable, Equatable {
    let bytes: Data?
    init(_ raw: Any?) throws {
        if let raw { bytes = try PropertyListSerialization.data(fromPropertyList: [raw], format: .binary, options: 0) }
        else { bytes = nil }
    }
    func decode() throws -> Any? {
        guard let bytes else { return nil }
        guard let values = try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [Any],
              values.count == 1 else { throw CocoaError(.coderReadCorrupt) }
        return values.first
    }
}
protocol PreferenceBackend {
    func get(_ option: DesktopOption) throws -> SavedSetting
    func set(_ option: DesktopOption, _ value: SavedSetting) throws
}
struct MacPreferences: PreferenceBackend {
    private func domain(_ option: DesktopOption) -> CFString {
        option.domain == UserDefaults.globalDomain ? kCFPreferencesAnyApplication : option.domain as CFString
    }
    func get(_ option: DesktopOption) throws -> SavedSetting {
        let app = domain(option)
        CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return try SavedSetting(CFPreferencesCopyValue(option.key as CFString, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost))
    }
    func set(_ option: DesktopOption, _ value: SavedSetting) throws {
        let app = domain(option)
        let raw = try value.decode()
        CFPreferencesSetValue(option.key as CFString, raw as CFPropertyList?, app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(app, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
              try get(option) == value else { throw CocoaError(.fileWriteNoPermission) }
    }
}

typealias DesktopPreset = [DesktopOption: SavedSetting]

/// A transaction contains the previous committed state and the unconfirmed delta.
/// Rollback uses compare-before-write, including after a crash or a second profile.
struct DesktopJournal: Codable {
    struct Entry: Codable { var before, written: SavedSetting }
    var original = [DesktopOption: Entry]()
    var trial = [DesktopOption: Entry]()

    mutating func preview(_ values: DesktopPreset, backend: PreferenceBackend, save: (Self) throws -> Void) throws {
        guard trial.isEmpty else { throw CocoaError(.fileWriteFileExists) }
        var changes = [DesktopOption: Entry]()
        for (key,value) in values {
            guard let raw = try value.decode(), key.accepts(raw) else { throw CocoaError(.coderInvalidValue) }
            let old = try backend.get(key)
            if value != old { changes[key] = Entry(before: old, written: value) }
        }
        trial = changes
        do {
            try save(self)
            for (key,entry) in trial {
                guard try backend.get(key) == entry.before else { throw CocoaError(.fileWriteFileExists) }
                try backend.set(key, entry.written)
            }
        } catch {
            try revert(backend: backend, save: save)
            throw error
        }
    }
    mutating func confirm(save: (Self) throws -> Void) throws {
        var next = self
        for (key,entry) in trial {
            let previous = original[key]
            let initial = previous.flatMap { $0.written == entry.before ? $0.before : nil } ?? entry.before
            next.original[key] = Entry(before: initial, written: entry.written)
        }
        next.trial = [:]
        try save(next)
        self = next
    }
    mutating func revert(all: Bool = false, backend: PreferenceBackend, save: (Self) throws -> Void) throws {
        for (key,entry) in trial where try backend.get(key) == entry.written {
            try backend.set(key,entry.before)
        }
        trial = [:]
        if all {
            for (key,entry) in original where try backend.get(key) == entry.written {
                try backend.set(key,entry.before)
            }
            original = [:]
        }
        try save(self)
    }
}
