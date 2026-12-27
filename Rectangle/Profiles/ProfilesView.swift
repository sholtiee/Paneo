import SwiftUI

@MainActor
struct ProfilesView: View {
    @ObservedObject private var store = AppearanceProfiles.shared
    @State private var selected: UUID?
    @State private var dialog: Dialog?
    @State private var name = ""

    private enum Dialog {
        case create, rename, delete, update, reset

        var title: String {
            switch self {
            case .create: return paneText("New profile", "Новый профиль")
            case .rename: return paneText("Rename profile", "Переименовать профиль")
            case .delete: return paneText("Delete profile?", "Удалить профиль?")
            case .update: return paneText("Replace saved settings?", "Заменить сохранённые настройки?")
            case .reset: return paneText("Reset this profile?", "Сбросить этот профиль?")
            }
        }
    }

    private var profile: AppearanceProfile? {
        store.profiles.first(where: { $0.id == selected }) ?? store.profiles.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker(paneText("Profile", "Профиль"), selection: Binding(get: { profile?.id }, set: { selected = $0 })) {
                    ForEach(store.profiles) { value in
                        Label(value.title, systemImage: value.template?.icon ?? "person.crop.square")
                            .tag(Optional(value.id))
                    }
                }
                .labelsHidden().frame(maxWidth: 250)
                Button { name = ""; dialog = .create } label: { Image(systemName: "plus") }
                    .help(paneText("Save current appearance as a profile", "Сохранить текущее оформление как профиль"))
                Menu {
                    if let profile {
                        if profile.template == nil {
                            Button(paneText("Rename…", "Переименовать…")) { name = profile.name; dialog = .rename }
                        }
                        Button(paneText("Export…", "Экспортировать…")) { store.export(profile) }
                    }
                    Button(paneText("Import…", "Импортировать…")) {
                        if let id = store.importProfile() { selected = id }
                    }
                    if let profile {
                        Divider()
                        if profile.template != nil {
                            Button(paneText("Restore defaults…", "Вернуть исходные настройки…")) { dialog = .reset }
                        } else {
                            Button(paneText("Delete…", "Удалить…"), role: .destructive) { dialog = .delete }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel(paneText("Profile options", "Действия с профилем"))
                Spacer()
                if let profile {
                    Button(paneText("Apply profile", "Применить профиль")) { store.apply(profile.id) }
                        .buttonStyle(.borderedProminent)
                }
            }.padding(.horizontal, 18).padding(.vertical, 12)
            Divider()
            if let profile {
                ProfileSettings(profile: profile, update: { dialog = .update })
                    .id(profile.id)
            }
            if !store.message.isEmpty || store.lastUsed != nil {
                Divider()
                HStack {
                    if !store.message.isEmpty {
                        Text(store.message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    } else if let last = store.profiles.first(where: { $0.id == store.lastUsed }) {
                        Text(paneText("Last used: ", "Последний профиль: ") + last.title)
                    }
                    Spacer()
                }.font(.callout).foregroundStyle(.secondary).padding(14)
            }
        }
        .alert(dialog?.title ?? "", isPresented: Binding(get: { dialog != nil }, set: { if !$0 { dialog = nil } }),
               presenting: dialog) { action in
            if action == .create || action == .rename {
                TextField(paneText("Name", "Название"), text: $name)
                Button(paneText("Save", "Сохранить")) {
                    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if action == .create {
                        if let id = store.capture(name: clean) { selected = id }
                    } else if var copy = profile {
                        copy.name = clean
                        store.modify(copy)
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 80)
            } else if let profile {
                switch action {
                case .delete:
                    Button(paneText("Delete", "Удалить"), role: .destructive) { store.remove(profile); selected = nil }
                case .reset: Button(paneText("Reset", "Сбросить")) { store.reset(profile) }
                default: Button(paneText("Update", "Обновить")) { _ = store.capture(profile) }
                }
            }
            Button(paneText("Cancel", "Отмена"), role: .cancel) {}
        } message: { action in
            switch action {
            case .create, .update:
                Text(paneText("Save the current wallpapers and the system options selected in Paneo.",
                              "Будут сохранены текущие обои и выбранные в Paneo системные параметры."))
            case .reset:
                Text(paneText("This will also clear the shortcut, layout and automation.",
                              "Сочетание клавиш, раскладка и автоматизация тоже будут сброшены."))
            default: EmptyView()
            }
        }
    }
}

@MainActor
private struct ProfileSettings: View {
    @ObservedObject private var store = AppearanceProfiles.shared
    @ObservedObject private var desktops = DesktopSettingsStore.shared
    @ObservedObject private var layouts = WorkspaceStore.shared
    @ObservedObject private var wallpapers = WallpaperCoordinator.shared
    @State private var recording = ShortcutRecordingObserver()
    let profile: AppearanceProfile
    let update: () -> Void

    private func binding<Value>(_ path: WritableKeyPath<AppearanceProfile, Value>) -> Binding<Value> {
        Binding(get: { profile[keyPath: path] }, set: { newValue in
            guard var copy = store.profiles.first(where: { $0.id == profile.id }) else { return }
            copy[keyPath: path] = newValue
            store.modify(copy)
        })
    }

    private var dailyTime: Binding<Date> {
        Binding(get: {
            let time = profile.dailyMinute ?? 540
            return Calendar.current.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let time = Calendar.current.dateComponents([.hour, .minute], from: date)
            binding(\.dailyMinute).wrappedValue = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        })
    }

    private var availableLayouts: [WorkspaceProfile] { layouts.archive.profiles.filter { $0.kind == .layout } }

    var body: some View {
        Form {
            Section {
                Picker(paneText("Wallpaper", "Обои"), selection: binding(\.wallpaper)) {
                    ForEach(AppearanceProfile.Wallpaper.allCases.filter { $0 != .snapshot || profile.captured != nil }, id: \.self) {
                        Text($0.title).tag($0)
                    }
                }
                if profile.wallpaper == .snapshot, let data = profile.captured,
                   let library = try? WallpaperLibrary.decode(data) {
                    let names = library.items.map(\.title).joined(separator: ", ")
                    Text(names.isEmpty ? paneText("Original desktop background", "Исходный фон рабочего стола") : names)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
                Picker(paneText("Window layout", "Раскладка окон"), selection: binding(\.layoutID)) {
                    Text(paneText("Leave unchanged", "Не менять")).tag(UUID?.none)
                    ForEach(availableLayouts) { item in Text(item.name).tag(Optional(item.id)) }
                    if let id = profile.layoutID, !availableLayouts.contains(where: { $0.id == id }) {
                        Text(paneText("Unavailable", "Недоступно")).tag(Optional(id))
                    }
                }
                if profile.layoutID != nil && !PaneCommands.shared.running {
                    Text(paneText("Window access is required only for this layout.",
                                  "Доступ к окнам нужен только для применения раскладки."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                if !profile.system.isEmpty {
                    Toggle(paneText("Apply system settings", "Применять системные настройки"), isOn: binding(\.includeSystem))
                    if profile.includeSystem {
                        Text(profile.system.keys.map(\.name).sorted().joined(separator: " · "))
                            .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                        if !desktops.enabled {
                            Text(paneText("Enable changes in System to include these options.",
                                          "Чтобы применить эти параметры, разрешите изменения в разделе «Система»."))
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Button(paneText("Update from current settings…", "Обновить из текущих настроек…"), action: update)
            } header: { Text(paneText("Appearance", "Оформление")) }

            Section {
                HStack {
                    Text(paneText("Keyboard shortcut", "Сочетание клавиш"))
                    Spacer()
                    MASShortcutViewRepresentable(defaultsKey: profile.shortcutKey,
                        validator: AppShortcutValidator(defaultsKey: profile.shortcutKey), recordingObserver: recording)
                        .frame(width: 158, height: 24)
                }
                Toggle(paneText("Every day", "Ежедневно"), isOn: Binding(get: { profile.dailyMinute != nil },
                    set: { binding(\.dailyMinute).wrappedValue = $0 ? 540 : nil }))
                if profile.dailyMinute != nil {
                    DatePicker(paneText("At", "Время"), selection: dailyTime, displayedComponents: .hourAndMinute)
                }
                Picker(paneText("When connected", "При подключении"), selection: binding(\.connectedDisplay)) {
                    Text(paneText("Off", "Выключено")).tag(String?.none)
                    Text(paneText("Any display", "Любой дисплей")).tag(Optional("*"))
                    ForEach(wallpapers.displays) { screen in Text(screen.name).tag(Optional(screen.id)) }
                    if let id = profile.connectedDisplay, id != "*", !wallpapers.displays.contains(where: { $0.id == id }) {
                        Text(paneText("Disconnected display", "Отключённый дисплей")).tag(Optional(id))
                    }
                }
                if profile.automated && !profile.system.isEmpty && profile.includeSystem {
                    Toggle(paneText("Allow automatic system changes", "Разрешить автоматические изменения системы"),
                           isOn: binding(\.allowAutomaticSystem))
                    Text(paneText("System changes revert after 15 seconds without confirmation.",
                                  "Без подтверждения изменения системы отменятся через 15 секунд."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            } header: { Text(paneText("Activation", "Включение")) }
        }.formStyle(.grouped)
    }
}
