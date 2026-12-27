import AppKit
import MASShortcut
import SwiftUI

struct PaneMenuPreferences: Codable, Equatable {
    static let storageKey = "paneoMenuOptions"

    enum Placement: String, Codable {
        case hidden, inline, submenu
    }

    var enabled = false
    var placements = [String: Placement]()
    var hidden = Set<String>()

    static func decode(_ data: Data?) -> Self {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }

    func placement(for group: PaneMenuGroup) -> Placement {
        placements[group.rawValue] ?? (group == .halves || group == .corners ? .inline : .submenu)
    }

    func includes(_ command: PaneCommand) -> Bool {
        !hidden.contains(command.stableID ?? command.id)
    }
}

enum PaneMenuGroup: String, CaseIterable {
    case halves, corners, size, move, displays, layouts, custom, tiling, snap, stash
    case thirds, fourths, fifths, sixths, eighths, ninths, twelfths, sixteenths
    case windows, tools

    var title: String {
        switch self {
        case .halves: return WindowActionCategory.halves.displayName
        case .corners: return WindowActionCategory.corners.displayName
        case .size: return WindowActionCategory.size.displayName
        case .move: return paneText("Move and center", "Перемещение и центрирование")
        case .displays: return paneText("Displays and Spaces", "Дисплеи и рабочие столы")
        case .layouts: return paneText("Layouts", "Раскладки")
        case .custom: return paneText("Custom actions", "Свои действия")
        case .tiling: return WindowActionCategory.tiling.displayName
        case .snap: return paneText("Snap and fill", "Привязка и заполнение")
        case .stash: return paneText("Window edges", "Края экрана")
        case .thirds: return WindowActionCategory.thirds.displayName
        case .fourths: return WindowActionCategory.fourths.displayName
        case .fifths: return paneText("Fifths", "Пятые доли")
        case .sixths: return WindowActionCategory.sixths.displayName
        case .eighths: return WindowActionCategory.eighths.displayName
        case .ninths: return WindowActionCategory.ninths.displayName
        case .twelfths: return WindowActionCategory.twelfths.displayName
        case .sixteenths: return WindowActionCategory.sixteenths.displayName
        case .windows: return paneText("Windows and apps", "Окна и приложения")
        case .tools: return paneText("Tools and history", "Инструменты и история")
        }
    }

    // Group by the catalog ID, never by a localized title or a user-supplied profile name.
    static func group(for command: PaneCommand) -> Self {
        let id = command.id
        if id.hasPrefix("layout:") { return .layouts }
        if id.hasPrefix("custom:") { return .custom }
        if id == "app-left-half" || id == "app-right-half" { return .tiling }
        if id.hasSuffix("-half") { return .halves }
        if id.hasSuffix("-third") || id.hasSuffix("-thirds") { return .thirds }
        if id.hasSuffix("-fourth") || id.hasSuffix("-fourths") { return .fourths }
        if id.hasSuffix("-fifth") { return .fifths }
        if id.hasSuffix("-sixth") { return .sixths }
        if id.hasSuffix("-eighth") { return .eighths }
        if id.hasSuffix("-ninth") { return .ninths }
        if id.hasSuffix("-twelfth") { return .twelfths }
        if id.hasSuffix("-sixteenth") { return .sixteenths }
        if id.contains("display") || id.hasSuffix("-space") { return .displays }
        if id.contains("stash") { return .stash }
        if id.hasPrefix("tile") || id.hasPrefix("cascade") || id.contains("stack") || id.hasSuffix("-quarters") || id == "tidy" { return .tiling }
        if id.hasPrefix("snap-") || id.hasPrefix("fill-") || id.hasPrefix("win-") { return .snap }
        if id.hasPrefix("move-") || id.hasPrefix("nudge-") || id.contains("center") { return .move }
        switch id {
        case "top-left", "top-right", "bottom-left", "bottom-right": return .corners
        case "fullscreen", "minimize", "hide-app", "close", "quit-app", "reveal-desktop-edge": return .windows
        case "left-todo", "right-todo", "reverse-all": return .tools
        default: return command.action != nil || id == "maximize-width" || id == "reasonable-size" ? .size : .tools
        }
    }

    @MainActor static func catalog() -> [Self: [PaneCommand]] {
        Dictionary(grouping: PaneCommands.shared.all.filter { $0.id != PaneCommands.mapID }, by: group)
    }
}

@MainActor
final class PaneMenuOptions: NSObject {
    static let shared = PaneMenuOptions()
    static let storageKey = PaneMenuPreferences.storageKey
    private var inserted = [NSMenuItem]()
    private var concealed = [NSMenuItem]()

    func restore() {
        for item in inserted { item.menu?.removeItem(item) }
        for item in concealed { item.isHidden = false }
        inserted.removeAll()
        concealed.removeAll()
    }

    func apply(to menu: NSMenu) {
        let preferences = PaneMenuPreferences.decode(UserDefaults.standard.data(forKey: Self.storageKey))
        apply(preferences, to: menu)
    }

    func apply(_ preferences: PaneMenuPreferences, to menu: NSMenu) {
        restore()
        guard preferences.enabled else { return }
        let items = menu.items
        let favorites = Set(items.compactMap { ($0.representedObject as? PaneCommand)?.key })

        // Hide only the contiguous WindowAction section and its separators. Todo items,
        // access warnings and the permanent footer keep their own visibility rules.
        if let first = items.firstIndex(where: isActionItem) {
            for item in items[first...] {
                guard isActionItem(item) || (item.isSeparatorItem && item.tag == 0) else { break }
                if !item.isHidden {
                    concealed.append(item)
                    item.isHidden = true
                }
            }
        }

        // Stay outside AppDelegate's counted dynamic range, even if it is rebuilt
        // between two menu openings. Tag 7105 belongs to the map and favorites.
        var index = items.lastIndex(where: { $0.tag == 7105 }).map { $0 + 1 } ?? 0
        func insert(_ item: NSMenuItem) {
            menu.insertItem(item, at: index)
            inserted.append(item)
            index += 1
        }
        let catalog = PaneMenuGroup.catalog()
        var previous: PaneMenuPreferences.Placement?
        for group in PaneMenuGroup.allCases {
            let placement = preferences.placement(for: group)
            guard placement != .hidden, let commands = catalog[group] else { continue }
            let visible = commands.filter { preferences.includes($0) && !favorites.contains($0.key) }
            guard !visible.isEmpty else { continue }
            if previous != nil && (previous == .inline || placement == .inline) { insert(.separator()) }
            if placement == .inline {
                for command in visible { insert(makeItem(command)) }
            } else {
                let parent = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
                let submenu = NSMenu(title: group.title)
                submenu.autoenablesItems = false
                for command in visible { submenu.addItem(makeItem(command)) }
                parent.submenu = submenu
                insert(parent)
            }
            previous = placement
        }
        if previous != nil { insert(.separator()) }
    }

    private func isActionItem(_ item: NSMenuItem) -> Bool {
        if item.representedObject is WindowAction { return true }
        guard let submenu = item.submenu, !submenu.items.isEmpty else { return false }
        return submenu.items.allSatisfy { $0.representedObject is WindowAction }
    }

    private func makeItem(_ command: PaneCommand) -> NSMenuItem {
        let item = NSMenuItem(title: command.title, action: #selector(performCommand(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = command
        if let action = command.action {
            item.image = action.image.copy() as? NSImage
            item.image?.size = NSSize(width: 18, height: 12)
        } else {
            item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
        }
        if command.id == "undo" { item.isEnabled = PaneHistory.shared.canUndo }
        if command.id == "redo" { item.isEnabled = PaneHistory.shared.canRedo }
        if !ApplicationToggle.shortcutsDisabled,
           let shortcut = ShortcutCycle.shortcut(forDefaultsKey: command.key),
           !MouseButtonShortcut.isMouseButton(shortcut),
           let key = shortcut.keyCodeStringForKeyEquivalent?.lowercased() {
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = shortcut.modifierFlags
        }
        return item
    }

    @objc private func performCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? PaneCommand else { return }
        PaneCommands.shared.run(command)
    }
}

struct MenuOptionsView: View {
    @ObservedObject private var workspace = WorkspaceStore.shared
    @AppStorage(PaneMenuPreferences.storageKey) private var data = Data()
    @State private var query = ""
    @State private var expanded = Set<PaneMenuGroup>()

    private var preferences: PaneMenuPreferences { .decode(data) }

    private func setting<T>(_ get: @escaping (PaneMenuPreferences) -> T,
                            _ set: @escaping (inout PaneMenuPreferences, T) -> Void) -> Binding<T> {
        Binding(get: { get(preferences) }, set: { value in
            var updated = preferences
            set(&updated, value)
            if let encoded = try? JSONEncoder().encode(updated) { data = encoded }
        })
    }

    var body: some View {
        let catalog = PaneMenuGroup.catalog()
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let groups = PaneMenuGroup.allCases.compactMap { group -> (group: PaneMenuGroup, commands: [PaneCommand])? in
            guard let commands = catalog[group] else { return nil }
            let matches = commands.filter { group.title.localizedCaseInsensitiveContains(search) || $0.matches(search) }
            return matches.isEmpty ? nil : (group, matches)
        }
        VStack(spacing: 0) {
            Toggle(isOn: setting(\.enabled, { $0.enabled = $1 })) {
                Text(paneText("Customize the menu bar", "Настроить меню Paneo")).font(.headline)
                Text(paneText("Turn off to use the standard menu without losing your choices.",
                              "Выключите, чтобы вернуть обычное меню и сохранить свои настройки."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .toggleStyle(.switch).frame(maxWidth: .infinity, alignment: .leading).padding(18)
            Divider()
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(paneText("Search groups and commands", "Поиск групп и команд"), text: $query)
                    .textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel(paneText("Clear search", "Очистить поиск"))
                }
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            List {
                ForEach(groups, id: \.group) { entry in
                    groupRow(entry.group, commands: entry.commands, searching: !search.isEmpty)
                }
            }
            .listStyle(.inset)
            .overlay { if groups.isEmpty { ContentUnavailableView.search(text: query) } }
            Divider()
            HStack {
                Text(paneText("The map and favorites stay at the top. Manage favorites in Commands.",
                              "Карта и избранное остаются вверху. Избранное настраивается в разделе «Команды»."))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(paneText("Reset groups", "Сбросить группы")) {
                    let reset = PaneMenuPreferences(enabled: preferences.enabled)
                    if let encoded = try? JSONEncoder().encode(reset) { data = encoded }
                }.disabled(preferences.placements.isEmpty && preferences.hidden.isEmpty)
            }.padding(12)
        }
    }

    private func groupRow(_ group: PaneMenuGroup, commands: [PaneCommand], searching: Bool) -> some View {
        let prefs = preferences
        let placement = setting({ $0.placement(for: group) }, { $0.placements[group.rawValue] = $1 })
        return DisclosureGroup(isExpanded: Binding(get: { searching || expanded.contains(group) }, set: { open in
            if open { expanded.insert(group) } else { expanded.remove(group) }
        })) {
            ForEach(commands, id: \.key) { command in
                Toggle(isOn: setting({ $0.includes(command) }, { prefs, visible in
                    let id = command.stableID ?? command.id
                    if visible { prefs.hidden.remove(id) } else { prefs.hidden.insert(id) }
                })) {
                    HStack(spacing: 10) {
                        if let action = command.action {
                            Image(nsImage: action.image).resizable().scaledToFit().frame(width: 23, height: 16)
                        } else {
                            Image(systemName: command.symbol).frame(width: 23).foregroundStyle(Color.accentColor)
                        }
                        Text(command.title).lineLimit(1).help(command.id)
                    }
                }.toggleStyle(.checkbox).padding(.vertical, 3)
            }
        } label: {
            HStack {
                Text(group.title).fontWeight(.medium)
                Text("\(commands.filter(prefs.includes).count)/\(commands.count)")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Picker(group.title, selection: placement) {
                    Text(paneText("Hidden", "Скрыть")).tag(PaneMenuPreferences.Placement.hidden)
                    Text(paneText("Inline", "В меню")).tag(PaneMenuPreferences.Placement.inline)
                    Text(paneText("Submenu", "Подменю")).tag(PaneMenuPreferences.Placement.submenu)
                }.labelsHidden().frame(width: 145)
            }.padding(.vertical, 5)
        }
    }
}
