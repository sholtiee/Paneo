import Cocoa
import SwiftUI
import MASShortcut
import Combine

enum PaneSection: String, CaseIterable, Identifiable {
    case desktop, layouts, commands, wallpapers, profiles, system, snap, gestures, stash, behavior, menu, general, diagnostics
    var id: String { rawValue }
    var needsWindows: Bool {
        [.desktop,.layouts,.commands,.snap,.gestures,.stash,.behavior].contains(self)
    }
    var name: String {
        switch self {
        case .profiles: return paneText("Profiles","Профили")
        case .wallpapers: return paneText("Wallpapers","Обои")
        case .system: return paneText("System","Система")
        case .diagnostics: return paneText("Diagnostics","Диагностика")
        case .desktop: return paneText("Displays","Дисплеи")
        case .layouts: return paneText("Layouts","Раскладки")
        case .commands: return paneText("Commands","Команды")
        case .snap: return paneText("Snap zones","Зоны привязки")
        case .gestures: return paneText("Gestures","Жесты")
        case .stash: return paneText("Window edges","Края экрана")
        case .behavior: return paneText("Behavior","Поведение")
        case .menu: return paneText("Menu bar","Строка меню")
        case .general: return paneText("General","Основные")
        }
    }
    var icon: String {
        switch self {
        case .profiles: return "square.stack.3d.up"
        case .wallpapers: return "photo.on.rectangle.angled"
        case .system: return "paintpalette"
        case .diagnostics: return "waveform.path.ecg"
        case .desktop: return "display.2"
        case .layouts: return "square.grid.2x2"
        case .commands: return "command"
        case .snap: return "rectangle.split.2x1"
        case .gestures: return "hand.draw"
        case .stash: return "sidebar.right"
        case .behavior: return "slider.horizontal.3"
        case .menu: return "menubar.rectangle"
        case .general: return "gearshape"
        }
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    convenience init() {
        let view = SettingsShell()
        let controller = NSHostingController(rootView:view)
        controller.sizingOptions = []
        let w = NSWindow(contentViewController:controller)
        w.styleMask = [.titled,.resizable,.miniaturizable,.closable,.fullSizeContentView]
        w.toolbarStyle = .unified
        w.isReleasedWhenClosed = false
        w.title = "Paneo"
        w.setContentSize(NSSize(width:1100,height:744))
        w.contentMinSize = NSSize(width:830,height:530)
        w.center()
        w.setFrameAutosaveName("Paneo.Settings")
        self.init(window:w)
        w.delegate = self
    }
    func windowWillClose(_ notification: Notification) { onClose?() }
}

struct SettingsShell: View {
    @State private var page: PaneSection? = .desktop
    @State private var expanded = true
    @State private var search = ""
    @ObservedObject private var wallpaper = WallpaperCoordinator.shared
    @State private var enabled = AXIsProcessTrusted()
    @State private var conflict = PaneoAccess.conflict()
    @State private var imported = false
    var body: some View {
        NavigationSplitView {
            List(selection:$page) {
                if search.isEmpty {
                    Section(paneText("Workspace","Рабочее пространство")) {
                        rows([.desktop,.layouts,.commands])
                    }
                    Section(paneText("Personalization","Оформление")) {
                        rows([.wallpapers,.profiles,.system])
                    }
                    Section(paneText("Window controls","Управление окнами"), isExpanded: $expanded) {
                        rows([.snap,.gestures,.stash,.behavior])
                    }
                    Section(paneText("Application","Приложение")) { rows([.menu,.general,.diagnostics]) }
                } else {
                    rows(PaneSection.allCases.filter { $0.name.localizedCaseInsensitiveContains(search) })
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: paneText("Find a section","Найти раздел"))
            .listStyle(.sidebar).navigationSplitViewColumnWidth(min:192,ideal:222,max:272)
            .safeAreaInset(edge:.bottom) {
                if !wallpaper.library.targets.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle").foregroundStyle(.secondary)
                        VStack(alignment:.leading,spacing:2) {
                            Text(PaneSection.wallpapers.name).font(.callout.weight(.medium))
                            Text(playbackStatus)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { wallpaper.togglePause() } label: {
                            Image(systemName: wallpaper.paused ? "play.fill" : "pause.fill")
                        }.buttonStyle(.borderless)
                            .accessibilityLabel(wallpaper.paused ? paneText("Resume wallpapers","Включить обои") : paneText("Pause wallpapers","Приостановить обои"))
                    }.padding(.horizontal,16).padding(.bottom,14)
                }
            }
        } detail: {
            VStack(spacing:0) {
                if (page ?? .desktop).needsWindows && (!enabled || conflict) {
                    HStack(spacing:12) {
                        Image(systemName:!enabled ? "lock.open" : "exclamationmark.triangle")
                            .font(.title3).foregroundStyle(.orange)
                        Text(!enabled ? paneText("Allow Paneo to move and resize windows.","Разрешите Paneo перемещать окна и менять их размер.") :
                             paneText("Quit Rectangle to enable Paneo’s shortcuts and snapping.","Завершите Rectangle, чтобы включить команды и привязку Paneo."))
                            .font(.callout).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        if !enabled { Button(paneText("Allow access…","Настроить доступ…")) { AppDelegate.instance.authorizeAccessibility(self) } }
                    }.padding(.horizontal,20).padding(.vertical,12)
                    Divider()
                }
                content.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            .navigationTitle((page ?? .desktop).name)
            .toolbar {
                if (page ?? .desktop).needsWindows {
                    ToolbarItem {
                        Button { page = .commands } label: { Label(paneText("Commands","Команды"),systemImage:"keyboard") }
                            .help(paneText("Keyboard shortcuts","Сочетания клавиш"))
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:.paneoStatus)) { _ in
            enabled = AXIsProcessTrusted(); conflict = PaneoAccess.conflict()
        }
        .onReceive(NotificationCenter.default.publisher(for:.configImported)) { _ in imported.toggle() }
        .onReceive(NotificationCenter.default.publisher(for:.paneoSection)) { n in
            if let p = n.object as? PaneSection { search = ""; expanded = true; page = p }
        }
    }

    private var playbackStatus: String {
        if wallpaper.paused { return paneText("Paused","Пауза") }
        if wallpaper.current.isEmpty {
            if !wallpaper.error.isEmpty { return paneText("Playback error","Ошибка воспроизведения") }
            let ids = Set(wallpaper.displays.map(\.id))
            if wallpaper.library.targets.allSatisfy({ ids.isDisjoint(with:$0.displays) }) {
                return paneText("Display disconnected","Экран отключён")
            }
            return paneText("Loading…","Загрузка…")
        }
        let statuses = wallpaper.current.keys.compactMap { wallpaper.reasons[$0] }
        if statuses.count == wallpaper.current.count, let reason = statuses.first { return reason }
        return paneText("Active","Активно")
    }

    private func rows(_ values:[PaneSection]) -> some View {
        ForEach(values) { item in Label(item.name,systemImage:item.icon).tag(item) }
    }
    @ViewBuilder private var content: some View {
        switch page ?? .desktop {
        case .wallpapers: WallpapersView()
        case .profiles: ProfilesView()
        case .system: SystemSettingsView()
        case .diagnostics: DiagnosticsView(enabled: enabled, conflict: conflict)
        case .desktop: DisplaySettings(page:$page,enabled:enabled && !conflict)
        case .layouts: WorkspacesView()
        case .commands: CommandsView()
        case .snap: SnapAreaSettingsView().id(imported)
        case .gestures: GestureSettingsView()
        case .stash: ExtraActionsView()
        case .behavior: BehaviorSettingsView().id(imported)
        case .menu: MenuOptionsView()
        case .general: AppSettingsView().id(imported)
        }
    }
}

struct DisplaySettings: View {
    @Binding var page:PaneSection?
    let enabled:Bool
    @State private var displays = NSScreen.screens
    @State private var windows = PaneDesktop.catalog()
    @State private var selection = 0
    @State private var useCursor = Defaults.useCursorScreenDetection.enabled
    @State private var moveCursor = Defaults.moveCursorAcrossDisplays.userEnabled
    @State private var autoRecover = UserDefaults.standard.bool(forKey:"recoverOnDisconnect")
    @State private var migrationResult = ""
    @State private var guide: WindowAction?
    private let presets: [WindowAction] = [.leftHalf,.rightHalf,.firstThird,.centerThird,.lastThird,.firstTwoThirds,.maximize]
    private var shownPreview: CGRect? {
        guard let guide, displays.indices.contains(selection) else { return nil }
        let screen = displays[selection]
        let params = WindowCalculationParameters(window: Window(id:nil,rect:screen.visibleFrame.insetBy(dx:120,dy:80)),
            usableScreens:UsableScreens(currentScreen:screen,numScreens:1),action:guide,lastAction:nil,ignoreTodo:false)
        guard var result = WindowCalculationFactory.calculationsByAction[guide]?.preview(params) else { return nil }
        GapTargetAdjuster().adjust(&result,action:guide,windowId:nil)
        return result.rect.screenFlipped
    }
    var body: some View {
        Form {
            Section {
                VStack(spacing:5) {
                    PaneDesktop(displays:displays,windows:windows,selected:selection,preview:shownPreview,onDisplay:{selection = $0})
                        .frame(height:198).padding(.top,5)
                    if displays.indices.contains(selection) {
                        let s = displays[selection]
                        Text(s.localizedName).font(.headline)
                        Text("\(Int(s.frame.width)) × \(Int(s.frame.height))   ·   \(Int(s.backingScaleFactor))×")
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    }
                    HStack(spacing:6) {
                        ForEach(presets,id:\.self) { action in
                            Button { guide = action == guide ? nil : action } label: {
                                Image(nsImage:action.image).resizable().scaledToFit().frame(width:22,height:16)
                                    .padding(.horizontal,7).padding(.vertical,5)
                                    .background(guide == action ? Color.accentColor.opacity(0.18):Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:7))
                            }.buttonStyle(.plain)
                             .accessibilityLabel(action.displayName ?? action.name)
                             .accessibilityAddTraits(guide == action ? .isSelected:[])
                             .help(action.displayName ?? action.name)
                        }
                    }.padding(.top,5)
                    if let guide, let frame = shownPreview {
                        let shortcut = ShortcutCycle.shortcut(for:guide)?.description ?? (enabled ? "" : guide.alternateDefault?.displayString() ?? "")
                        Text((guide.displayName ?? guide.name) + "   ·   \(Int(frame.width)) × \(Int(frame.height))   " + shortcut)
                            .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        Text(paneText("Choose a position to preview it here.","Выберите положение для предпросмотра на карте."))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button { page = .layouts } label: { Label(paneText("Edit layouts","Редактор раскладок"),systemImage:"rectangle.split.3x1") }
                        Button {
                            WorkspaceStore.shared.capture()
                            page = .layouts
                        } label: { Label(paneText("Save layout","Сохранить раскладку"),systemImage:"plus") }
                            .buttonStyle(.borderedProminent).disabled(!enabled)
                    }.padding(.vertical,10)
                }.frame(maxWidth:.infinity)
            } header: {
                HStack {
                    Text(paneText("Desktop map","Карта рабочего стола"))
                    Spacer()
                    Button { reload() } label: { Image(systemName:"arrow.clockwise") }
                        .buttonStyle(.plain).help(paneText("Refresh windows","Обновить окна"))
                }
            }
            if PaneoAccess.hasLegacySettings && !UserDefaults.standard.bool(forKey:"paneoDidImport") {
                Section {
                    HStack {
                        Text(paneText("Bring your shortcuts and snap zones from Rectangle.","Перенесите сочетания клавиш и зоны привязки из Rectangle."))
                        Spacer()
                        Button(paneText("Import…","Перенести…")) { migrate() }
                    }
                }
            }
            if !migrationResult.isEmpty { Text(migrationResult).foregroundStyle(.secondary) }
            Section(paneText("Across displays","Между дисплеями")) {
                Toggle(paneText("Send windows to the display under the pointer","Перемещать окно на дисплей под указателем"),isOn:$useCursor)
                    .onChange(of:useCursor) { _, flag in Defaults.useCursorScreenDetection.enabled = flag }
                Toggle(paneText("Move the pointer with the window","Перемещать указатель вместе с окном"),isOn:$moveCursor)
                    .onChange(of:moveCursor) { _, flag in Defaults.moveCursorAcrossDisplays.enabled = flag }
                Toggle(paneText("Bring missing windows back after disconnect","Возвращать недоступные окна при отключении дисплея"),isOn:$autoRecover)
                    .onChange(of:autoRecover) { _, flag in UserDefaults.standard.set(flag,forKey:"recoverOnDisconnect") }
                Button(paneText("Recover missing windows","Вернуть окна на экран")) { PaneHistory.shared.recover() }.disabled(!enabled)
            }
            if MacTilingDefaults.tilingByEdgeDrag.enabled && !Defaults.windowSnapping.userDisabled {
                Section {
                    Text(paneText("macOS and Paneo both snap windows at screen edges. Choose one in Snap zones or in Desktop & Dock.","Привязка к краям включена и в macOS, и в Paneo. Оставьте её в одном месте: в разделе «Зоны привязки» или «Рабочий стол и Dock»."))
                    Button(paneText("Open Desktop & Dock","Открыть настройки Dock")) { MacTilingDefaults.openSystemSettings() }
                }
            }
        }.formStyle(.grouped)
         .onReceive(NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)) { _ in reload() }
         .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in reload() }
    }
    func reload() { displays = NSScreen.screens; windows = PaneDesktop.catalog(); selection = min(selection,max(0,displays.count-1)) }
    func migrate() {
        if PaneoAccess.importLegacy() {
            migrationResult = paneText("Settings imported. Relaunch Paneo to apply them.","Настройки перенесены. Перезапустите Paneo, чтобы их применить.")
        }
    }
}

struct CommandsView: View {
    @State private var query = ""
    @State private var filter = 0
    @State private var recording = ShortcutRecordingObserver()
    @State private var favorites = UserDefaults.standard.stringArray(forKey:PaneCommands.menuKey) ?? ["undo","redo","save-layout"]
    @State private var editing: WindowAction?
    @ObservedObject private var workspace = WorkspaceStore.shared
    var body: some View {
        let commands = PaneCommands.shared.all.filter { cmd in
            cmd.matches(query) && (filter == 0 || (filter == 1 && favorites.contains(cmd.stableID ?? cmd.id)) ||
                                    (filter == 2 && cmd.action == nil) || (filter == 3 && ShortcutCycle.shortcut(forDefaultsKey:cmd.key) != nil))
        }
        VStack(spacing:0) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(paneText("Search by name or action ID","Название или идентификатор команды"),text:$query).textFieldStyle(.plain)
                if !query.isEmpty { Button { query = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain) }
                Picker("",selection:$filter) {
                    Text(paneText("All","Все")).tag(0)
                    Text(paneText("In menu","В меню")).tag(1)
                    Text(paneText("Extended","Расширенные")).tag(2)
                    Text(paneText("Assigned","Назначенные")).tag(3)
                }.labelsHidden().frame(width:146)
            }.padding(.horizontal,20).padding(.vertical,13)
            Divider()
            List(commands) { cmd in
                HStack(spacing:12) {
                    if let a = cmd.action {
                        Image(nsImage:a.image).resizable().scaledToFit().frame(width:25,height:17)
                    } else { Image(systemName:cmd.symbol).frame(width:25).foregroundStyle(Color.accentColor) }
                    Text(cmd.title).lineLimit(1).help(cmd.id)
                    Spacer()
                    if let a = cmd.action, a == .tileRows || a == .largerWidth {
                        Button { editing = a } label: { Image(systemName:"gearshape") }
                            .buttonStyle(.borderless)
                            .popover(isPresented:Binding(get:{ editing == a },set:{ if !$0 { editing = nil } })) {
                                OptionPopover(action:a).padding(10)
                            }
                    }
                    MASShortcutViewRepresentable(defaultsKey:cmd.key, validator:cmd.action == nil ? AppShortcutValidator(defaultsKey:cmd.key) : (Defaults.allowAnyShortcut.enabled ? PassthroughShortcutValidator() : MASShortcutValidator()),recordingObserver:recording,recordsMouseButtons:cmd.action != nil)
                        .frame(width:146,height:24).id(cmd.key)
                    if cmd.id != PaneCommands.mapID {
                        Button {
                            if favorites.contains(cmd.stableID ?? cmd.id) { favorites.removeAll { $0 == (cmd.stableID ?? cmd.id) } } else { favorites.append(cmd.stableID ?? cmd.id) }
                            UserDefaults.standard.set(favorites,forKey:PaneCommands.menuKey)
                        } label: {
                            Image(systemName:favorites.contains(cmd.stableID ?? cmd.id) ? "star.fill":"star").frame(width:20)
                                .foregroundStyle(favorites.contains(cmd.stableID ?? cmd.id) ? Color.accentColor : Color.secondary)
                        }.buttonStyle(.plain).help(paneText("Show in favorites","В избранное меню"))
                    } else { Color.clear.frame(width:20,height:1) }
                }.padding(.vertical,5)
            }.listStyle(.inset)
             .overlay { if commands.isEmpty { ContentUnavailableView.search(text:query) } }
            Divider()
            HStack { Text(paneText("Star commands to pin them in the menu bar.","Отметьте звёздочкой команды для быстрого доступа из строки меню."))
                Spacer();Text("\(commands.count)").monospacedDigit() }.font(.caption).foregroundStyle(.secondary).padding(12)
        }
    }
}

private struct OptionPopover:NSViewRepresentable {
    let action:WindowAction
    func makeNSView(context:Context)->NSView { action == .tileRows ? TileSettingsView() : WidthSettingsView() }
    func updateNSView(_ nsView:NSView,context:Context) {}
}
