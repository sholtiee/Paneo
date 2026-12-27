/// Config.swift

import Foundation
import MASShortcut

extension Defaults {
    static func encoded() -> String? {
        guard let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String else { return nil }

        var shortcuts = [String: Shortcut]()
        for action in WindowAction.active {
            if let masShortcut = ShortcutCycle.shortcut(for: action) {
                shortcuts[action.name] = Shortcut(masShortcut: masShortcut)
            }
        }
        for defaultsKey in TodoManager.defaultsKeys + StackBadgeManager.defaultsKeys {
            guard
                let shortcutDict = UserDefaults.standard.dictionary(forKey: defaultsKey),
                let dictTransformer = ValueTransformer(forName: NSValueTransformerName(rawValue: MASDictionaryTransformerName)),
                let shortcut = dictTransformer.transformedValue(shortcutDict) as? MASShortcut
            else {
                continue
            }
            shortcuts[defaultsKey] = Shortcut(masShortcut: shortcut)
        }

        var codableDefaults = [String: CodableDefault]()
        for exportableDefault in Defaults.array {
            codableDefaults[exportableDefault.key] = exportableDefault.toCodable()
        }
        // An untouched material preference must still allow Glass on the first explicit blur enable.
        if !blurMaterial.hasSelection {
            codableDefaults.removeValue(forKey: blurMaterial.key)
        }
        // An unset opacity follows the active preview style after import.
        if UserDefaults.standard.object(forKey: footprintAlpha.key) == nil {
            codableDefaults.removeValue(forKey: footprintAlpha.key)
        }

        let config = Config(bundleId: "io.github.sholtiee.Paneo",
                            version: version,
                            shortcuts: shortcuts,
                            defaults: codableDefaults,
                            paneo: PaneConfig.snapshot())

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let encodedJson = try? encoder.encode(config) {
            if let jsonString = String(data: encodedJson, encoding: .utf8) {
                return jsonString
            }
        }
        return nil
    }

    static func convert(jsonString: String) -> Config? {
        guard let jsonData = jsonString.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        return try? decoder.decode(Config.self, from: jsonData)
    }

    static func readConfig(fileUrl: URL) -> Config? {
        guard let file = try? FileHandle(forReadingFrom: fileUrl) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 1_048_577), data.count <= 1_048_576,
              let value = try? JSONDecoder().decode(Config.self, from: data),
              ["io.github.sholtiee.Paneo", "com.knollsoft.Rectangle"].contains(value.bundleId),
              value.defaults.count <= 512, value.shortcuts.count <= 1024,
              value.shortcuts.allSatisfy({ $0.key.utf8.count <= 128 && $0.value.validForImport(mouse: true) }),
              value.defaults.allSatisfy({ key, item in
                  key.utf8.count <= 128 && (-1_000_000_000...1_000_000_000).contains(item.int ?? 0)
                      && abs(item.float ?? 0) <= 1_000_000 && abs(item.double ?? 0) <= 1_000_000
              }) else { return nil }
        if let paneo = value.paneo {
            guard Thread.isMainThread else { return nil }
            let valid = MainActor.assumeIsolated {
                let extended = Set(PaneCommands.shared.extended.filter { $0.stableID == nil }.map(\.id))
                return paneo.valid(extended: extended, builtIn: Set(PaneCommand.builtin.map(\.id)))
            }
            guard valid else { return nil }
        }
        return value
    }

    @discardableResult
    static func load(fileUrl: URL, notificationCenter: NotificationCenter = .default) -> Bool {
        guard let config = readConfig(fileUrl: fileUrl) else { return false }
        return applyConfig(config, active: false, notificationCenter: notificationCenter)
    }

    static func applyConfig(_ config: Config, active: Bool, notificationCenter: NotificationCenter = .default) -> Bool {
        guard let dictTransformer = ValueTransformer(forName: NSValueTransformerName(rawValue: MASDictionaryTransformerName)) else { return false }
        let localOnly: Set<String> = ["launchOnLogin", "hideMenubarIcon", "stackAllSkipConfirmation", "newWindowAction",
                                      "todoMode", "todoApplication", "windowSnapping", "greenButtonOverride", "allowAnyShortcut",
                                      "autoMaximize", "doubleClickTitleBar", "systemWideMouseDown"]
        for availableDefault in Defaults.array {
            if !active && localOnly.contains(availableDefault.key) { continue }
            if let codedDefault = config.defaults[availableDefault.key] {
                availableDefault.load(from: codedDefault)
            }
        }

        for action in WindowAction.active {
            let importedShortcut = config.shortcuts[action.name] ?? action.aliasName.flatMap { config.shortcuts[$0] }
            if let importedShortcut, importedShortcut.keyCode >= 0 {
                let shortcut = importedShortcut.toMASSHortcut()
                let dictValue = dictTransformer.reverseTransformedValue(shortcut)
                UserDefaults.standard.setValue(dictValue, forKey: action.name)
            } else {
                UserDefaults.standard.removeObject(forKey: action.name)
            }
        }
        for defaultsKey in TodoManager.defaultsKeys + StackBadgeManager.defaultsKeys {
            if let importedShortcut = config.shortcuts[defaultsKey], importedShortcut.keyCode >= 0 {
                let shortcut = importedShortcut.toMASSHortcut()
                let dictValue = dictTransformer.reverseTransformedValue(shortcut)
                UserDefaults.standard.setValue(dictValue, forKey: defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
            }
        }

        config.paneo?.write(active: active, transformer: dictTransformer)
        Notification.Name.configImported.post(center: notificationCenter)
        return true
    }

    static func loadFromSupportDir() {
        if let rectangleSupportURL = getSupportDir()?
            .appendingPathComponent("Paneo", isDirectory: true) {

            let configURL = rectangleSupportURL.appendingPathComponent("PaneoConfig.json")

            let exists = try? configURL.checkResourceIsReachable()
            if exists == true {
                // Defense-in-depth: any process running as this user can drop
                // a RectangleConfig.json in Application Support and have it
                // silently applied on next launch, overwriting shortcuts and
                // defaults. Require the user to confirm before loading.
                //
                // We also refuse symlinks (could redirect reads elsewhere) and
                // any file with world-write permission (suggests tampering).
                let path = configURL.path
                let fm = FileManager.default
                var isSafe = true

                if let attrs = try? fm.attributesOfItem(atPath: path) {
                    if (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                        isSafe = false
                    }
                    if let perms = attrs[.posixPermissions] as? NSNumber,
                       (perms.intValue & 0o002) != 0 {
                        isSafe = false
                    }
                }

                guard isSafe else {
                    AlertUtil.oneButtonAlert(
                        question: String(localized: "Refused to load PaneoConfig.json"),
                        text: String(localized: "The configuration file at \(path) is a symlink or world-writable. Paneo has refused to load it. Remove the file or fix its permissions and try again.")
                    )
                    return
                }

                let response = AlertUtil.twoButtonAlert(
                    question: String(localized: "Apply Paneo configuration?"),
                    text: String(localized: "A configuration file was found at \(path). Applying it will overwrite your current Paneo shortcuts and preferences. Apply now?"),
                    confirmText: String(localized: "Apply"),
                    cancelText: String(localized: "Cancel")
                )
                guard response == .alertFirstButtonReturn else {
                    return
                }

                guard load(fileUrl: configURL) else {
                    AlertUtil.oneButtonAlert(question: paneText("Import failed", "Ошибка импорта"),
                                             text: paneText("Invalid or unsupported configuration.", "Неверная или неподдерживаемая конфигурация."))
                    return
                }
                do {
                    let newFilename = "PaneoConfig\(timestamp()).json"

                    try fm.moveItem(atPath: configURL.path, toPath: rectangleSupportURL.appendingPathComponent(newFilename).path)
                } catch {
                    do {
                        try fm.removeItem(at: configURL)
                    } catch {
                        AlertUtil.oneButtonAlert(
                            question: String(localized: "Could not finish importing settings"),
                            text: String(localized: "After importing, Paneo could not rename or remove PaneoConfig.json in \(rectangleSupportURL.path).")
                        )
                    }
                }
            }
        }
    }

    private static func getSupportDir() -> URL? {
        let paths = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        return paths.isEmpty ? nil : paths[0]
    }

    private static func timestamp() -> String {
        let date = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "y-MM-dd_H-mm-ss-SSSS"
        return formatter.string(from: date)
    }
}

struct Config: Codable {
    let bundleId: String
    let version: String
    let shortcuts: [String: Shortcut]
    let defaults: [String: CodableDefault]
    var paneo: PaneConfig? = nil
}

/// Optional extension. The ordinary Rectangle section remains readable by older versions.
/// Membership is checked before any file-supplied key can reach UserDefaults.
struct PaneConfig: Codable {
    static let favoritesKey = "paneoFavoriteCommands"
    static let recoveryKey = "recoverOnDisconnect"
    static let gestureKey = "Paneo.gestureOptions.v2"
    static let stashKey = "paneExtrasPreferences"
    static let spaceKeys: Set<String> = ["paneSystemNextSpace", "paneSystemPreviousSpace"]
    private static let prefix = "paneCmd_"

    var version = 1
    var favorites = ["undo", "redo", "save-layout"]
    var recoverOnDisconnect = false
    var gestures = GestureOptions()
    var stash = PaneExtraPreferences()
    var menu: PaneMenuPreferences?
    var shortcuts = [String: Shortcut]()

    private static func commandID(_ key: String) -> String? {
        guard key.hasPrefix(prefix) else { return nil }
        let hex = key.dropFirst(prefix.count)
        guard !hex.isEmpty, hex.count <= 192, hex.count.isMultiple(of: 2),
              hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        var bytes = [UInt8]()
        var index = hex.startIndex
        while index < hex.endIndex {
            let end = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<end], radix: 16) else { return nil }
            bytes.append(byte)
            index = end
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    private static func isProfile(_ id: String) -> Bool {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false)
        return parts.count == 2 && (parts[0] == "layout" || parts[0] == "custom")
            && UUID(uuidString: String(parts[1]))?.uuidString == String(parts[1])
    }

    static func snapshot(_ defaults: UserDefaults = .standard) -> Self {
        var config = Self()
        config.favorites = defaults.stringArray(forKey: favoritesKey) ?? config.favorites
        config.recoverOnDisconnect = defaults.bool(forKey: recoveryKey)
        let decoder = JSONDecoder()
        config.menu = PaneMenuPreferences.decode(defaults.data(forKey: PaneMenuPreferences.storageKey))
        if let data = defaults.data(forKey: gestureKey), let value = try? decoder.decode(GestureOptions.self, from: data) {
            config.gestures = value
        }
        if let data = defaults.data(forKey: stashKey), let value = try? decoder.decode(PaneExtraPreferences.self, from: data) {
            config.stash = value
        }
        for key in defaults.dictionaryRepresentation().keys where spaceKeys.contains(key) || commandID(key) != nil {
            if let shortcut = ShortcutCycle.shortcut(forDefaultsKey: key, userDefaults: defaults) {
                config.shortcuts[key] = Shortcut(masShortcut: shortcut)
            } else if defaults.dictionary(forKey: key)?.isEmpty == true {
                // An explicit unbind must survive a registered default shortcut.
                config.shortcuts[key] = Shortcut(0, -1)
            }
        }
        return config
    }

    static func resetShortcuts(in defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where spaceKeys.contains(key) || key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }

    func valid(extended: Set<String>, builtIn: Set<String>) -> Bool {
        if let menu {
            guard menu.placements.count <= PaneMenuGroup.allCases.count, menu.hidden.count <= 2048,
                  menu.placements.keys.allSatisfy({ PaneMenuGroup(rawValue:$0) != nil }),
                  menu.hidden.allSatisfy({ $0.utf8.count <= 96 }) else { return false }
        }
        guard version == 1, favorites.count <= 1024, Set(favorites).count == favorites.count,
              favorites.allSatisfy({ $0.utf8.count <= 96 && (extended.contains($0) || builtIn.contains($0) || Self.isProfile($0)) }),
              shortcuts.count <= 1024, gestures.validForImport,
              (12...32).contains(stash.iconSize), (0...1).contains(stash.showDelay), (0...1).contains(stash.hideDelay),
              (0...64).contains(stash.sliver), (1...200).contains(stash.nudge),
              ["nearest", "left", "right", "up", "down"].contains(stash.bulkEdge) else { return false }
        return shortcuts.allSatisfy { key, shortcut in
            guard shortcut.validForImport(mouse: false) else { return false }
            if Self.spaceKeys.contains(key) {
                return shortcut.keyCode == -1 || !NSEvent.ModifierFlags(rawValue: shortcut.modifierFlags).gestureKeys.isEmpty
            }
            guard let id = Self.commandID(key) else { return false }
            return extended.contains(id) || Self.isProfile(id)
        }
    }

    /// Applying passive preferences cannot start a listener, trigger recovery,
    /// replace shortcuts that post keystrokes, or turn on stashing.
    func importing(active: Bool) -> Self {
        guard !active else { return self }
        var copy = self
        copy.gestures.radial.enabled = false
        copy.gestures.quick.enabled = false
        copy.gestures.move.enabled = false
        copy.gestures.resize.enabled = false
        copy.gestures.trackpad.enabled = false
        copy.gestures.panelEnabled = false
        copy.gestures.targetsEnabled = false
        copy.recoverOnDisconnect = false
        copy.stash.enabled = false
        copy.shortcuts.removeAll()
        return copy
    }

    func write(active: Bool, transformer: ValueTransformer, defaults: UserDefaults = .standard) {
        let value = importing(active: active)
        if let menu = value.menu { defaults.set(try? JSONEncoder().encode(menu),forKey: PaneMenuPreferences.storageKey) }
        defaults.set(value.favorites, forKey: Self.favoritesKey)
        defaults.set(value.recoverOnDisconnect, forKey: Self.recoveryKey)
        defaults.set(try? JSONEncoder().encode(value.gestures), forKey: Self.gestureKey)
        defaults.set(try? JSONEncoder().encode(value.stash), forKey: Self.stashKey)
        guard active else { return }
        Self.resetShortcuts(in: defaults)
        for (key, shortcut) in value.shortcuts {
            if shortcut.keyCode == -1 { defaults.set([String: Int](), forKey: key) }
            else { defaults.set(transformer.reverseTransformedValue(shortcut.toMASSHortcut()), forKey: key) }
        }
    }
}

private extension GestureOptions {
    var validForImport: Bool {
        let mask: NSEvent.ModifierFlags = [.shift, .control, .command, .option]
        let triggers = bindings.map(\.1) + [trackpad]
        guard triggers.allSatisfy({ (0...16).contains($0.button) && $0.isValid && $0.modifiers & ~mask.rawValue == 0 }),
              trackpad.button == 0, dragModifiers & ~mask.rawValue == 0,
              (6...96).contains(safeDistance), (110...800).contains(longDistance),
              normalActions.count == 8, longActions.count == 8, quickActions.count == 4,
              (1...10).contains(panelActions.count), targets.count <= 1024, Set(targets).count == targets.count else { return false }
        func allowed(_ action: GestureAction, quick: Bool) -> Bool {
            switch action {
            case .custom, .layout, .disabled: return true
            case .command(let id): return GestureCommandGroup.allowed.contains(id)
            case .window(let window):
                return GestureAction.placements.contains(window) || (quick && GestureAction.quickExtras.contains(window))
            }
        }
        return (normalActions + longActions + panelActions).allSatisfy { allowed($0, quick: false) }
            && quickActions.allSatisfy { allowed($0, quick: true) }
    }
}

private extension Shortcut {
    func validForImport(mouse: Bool) -> Bool {
        let allowed: NSEvent.ModifierFlags = [.control, .option, .shift, .command, .function, .numericPad, .capsLock]
        guard modifierFlags & ~allowed.rawValue == 0 else { return false }
        return (-1...191).contains(keyCode) || (mouse && keyCode >= 0 && MouseButtonShortcut.buttonNumber(forKeyCode: keyCode) != nil)
    }
}
