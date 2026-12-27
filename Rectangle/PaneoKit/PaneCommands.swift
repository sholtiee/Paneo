import Cocoa
import MASShortcut
import Carbon
import Combine

struct PaneCommand: Identifiable {
    let id: String
    let title: String
    var action: WindowAction?
    var symbol: String = "rectangle.dashed"
    var stableID: String? = nil
    var key: String {
        if let action { return action.name }
        return "paneCmd_" + Data((stableID ?? id).utf8).map { String(format: "%02x", $0) }.joined()
    }
    static func slug(_ name: String) -> String {
        name.map { $0.isUppercase ? "-" + $0.lowercased() : String($0) }.joined()
    }
    static let builtin: [Self] = WindowAction.active.map { a in
        let clean = slug(a.name)
        return Self(id: clean, title: a.settingsDisplayName ?? a.displayName ?? clean.replacingOccurrences(of: "-", with: " ").capitalized, action: a)
    }
    func matches(_ text: String) -> Bool {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || title.localizedCaseInsensitiveContains(q) || id.replacingOccurrences(of: "-", with: " ").localizedCaseInsensitiveContains(q.replacingOccurrences(of: "-", with: " "))
    }
}

@MainActor
final class PaneCommands: NSObject {
    static let shared = PaneCommands()
    private let binder = MASShortcutBindingStore()
    private var bound = Set<String>()
    private var subscriptions = Set<AnyCancellable>()
    private var recording = false
    private var awake = true
    private(set) var running = false
    private var last: PaneCommand?
    static let mapID = "paneo-map"
    static let menuKey = "paneoFavoriteCommands"

    var extended: [PaneCommand] {
        let workspace = WorkspaceStore.shared
        let first = [
            PaneCommand(id: Self.mapID, title: paneText("Open Paneo Map","Открыть карту Paneo"), symbol: "macwindow.on.rectangle"),
            PaneCommand(id:"undo",title:paneText("Undo window move","Отменить перемещение"),symbol:"arrow.uturn.backward"),
            PaneCommand(id:"redo",title:paneText("Redo window move","Повторить перемещение"),symbol:"arrow.uturn.forward"),
            PaneCommand(id:"recover",title:paneText("Recover missing windows","Вернуть окна на экран"),symbol:"lifepreserver"),
            PaneCommand(id:"save-layout",title:paneText("Save current layout","Сохранить раскладку"),symbol:"square.and.arrow.down"),
            PaneCommand(id:"last",title:paneText("Repeat last action","Повторить действие"),symbol:"repeat"),
            PaneCommand(id:"pin",title:paneText("Toggle pin mode","Переключить закрепление"),symbol:"pin"),
            PaneCommand(id:"reflow-pin",title:paneText("Reflow pinned window","Обновить закрепление"),symbol:"pin.fill"),
            PaneCommand(id:"fullscreen", title:paneText("Toggle full screen","На весь экран"), symbol:"arrow.up.left.and.arrow.down.right"),
            PaneCommand(id:"minimize", title:paneText("Minimize window","Свернуть окно"), symbol:"minus.circle"),
            PaneCommand(id:"hide-app", title:paneText("Hide app","Скрыть приложение"), symbol:"eye.slash"),
            PaneCommand(id:"close", title:paneText("Close window","Закрыть окно"), symbol:"xmark.circle"),
            PaneCommand(id:"quit-app", title:paneText("Quit app","Завершить приложение"), symbol:"power")
        ]
        let layouts = workspace.archive.profiles.filter { $0.kind == .layout }.map {
            PaneCommand(id:"layout:"+$0.name, title:$0.name, symbol:"square.grid.2x2", stableID:"layout:"+$0.id.uuidString)
        }
        let custom = workspace.archive.profiles.filter { $0.kind == .custom }.map {
            PaneCommand(id:"custom:"+$0.name, title:$0.name, symbol:"rectangle.dashed", stableID:"custom:"+$0.id.uuidString)
        }
        let extras = PaneExtras.shared.commands.map { PaneCommand(id:$0.id, title:$0.title,symbol:$0.id.contains("stash") ? "sidebar.right" : "rectangle.split.2x1") }
        return first + layouts + custom + extras
    }

    var all: [PaneCommand] {
        var seen = Set<String>()
        return (PaneCommand.builtin + extended).filter { seen.insert($0.id).inserted }
    }
    func find(_ id: String) -> PaneCommand? {
        let key = id == "cascade-app" ? "cascade-active-app" : id
        return all.first { $0.id == key || $0.action?.aliasName.map(PaneCommand.slug) == key }
    }
    var favorites: [PaneCommand] {
        let ids = UserDefaults.standard.stringArray(forKey: Self.menuKey) ?? ["undo","redo","save-layout"]
        let commands = all
        return ids.compactMap { id in commands.first { ($0.stableID ?? $0.id) == id } }
    }

    func start() {
        guard !running else { return }
        running = true
        WorkspaceStore.shared.start()
        PaneExtras.shared.start()
        PaneGestures.shared.start()
        if let cmd = find(Self.mapID) {
            binder.registerDefaultShortcuts([cmd.key: MASShortcut(keyCode: kVK_Space, modifierFlags: [.control, .option])])
        }
        let center = NotificationCenter.default
        center.publisher(for: .shortcutRecording).sink { [weak self] note in
            self?.recording = (note.object as? Bool) == true
            self?.refreshBindings()
        }.store(in: &subscriptions)
        center.publisher(for: .frontAppChanged).sink { [weak self] _ in self?.refreshBindings() }.store(in: &subscriptions)
        let ws = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.didWakeNotification] {
            ws.publisher(for: event).receive(on: RunLoop.main).sink { [weak self] n in
                self?.awake = n.name != NSWorkspace.sessionDidResignActiveNotification
                self?.refreshBindings(force:true)
            }.store(in: &subscriptions)
        }
        WorkspaceStore.shared.$archive.dropFirst().debounce(for:.milliseconds(150), scheduler:RunLoop.main)
            .sink { [weak self] _ in self?.refreshBindings(force:true) }.store(in:&subscriptions)
        refreshBindings()
    }

    func stop() {
        guard running else { return }
        running = false
        subscriptions.removeAll()
        refreshBindings()
        WorkspaceStore.shared.suspendWindowControl()
        PaneGestures.shared.stop()
        PaneExtras.shared.stop()
    }

    func refreshBindings(force: Bool = false) {
        let list = running && awake && !recording && !ApplicationToggle.shortcutsDisabled ? extended : []
        let wanted = Set(list.map(\.key))
        for key in force ? bound : bound.subtracting(wanted) {
            binder.breakBinding(withDefaultsKey:key)
            bound.remove(key)
        }
        for item in list where bound.insert(item.key).inserted {
            binder.bindShortcut(withDefaultsKey:item.key) { [weak self] in
                guard let self, self.running, !self.recording, self.awake, !ApplicationToggle.shortcutsDisabled else { return }
                guard let updated = self.extended.first(where: { $0.key == item.key }) else { return }
                self.run(updated)
            }
        }
    }

    func remember(_ action: WindowAction) {
        last = PaneCommand.builtin.first { $0.action == action }
    }

    func run(_ item: PaneCommand, on supplied: AccessibilityElement? = nil, screen: NSScreen? = nil, source: ExecutionSource = .menuItem) {
        if item.id == Self.mapID { MapPanel.shared.show(); return }
        guard running, AXIsProcessTrusted(), !PaneoAccess.conflict(), !ApplicationToggle.shortcutsDisabled else { NSSound.beep(); return }
        switch item.id {
        case "undo", "redo": PaneHistory.shared.replay(redo:item.id == "redo"); return
        case "recover": PaneHistory.shared.recover(); return
        case "save-layout": WorkspaceStore.shared.capture(); return
        case "last":
            if let last { run(last, on:supplied, screen:screen, source:source) }
            return
        case "pin":
            Defaults.todo.enabled = true
            if Defaults.todoApplication.value == nil, let id = (supplied ?? AccessibilityElement.getFocusedWindowElement())?.bundleIdentifier {
                Defaults.todoApplication.value = id
            }
            TodoManager.setTodoMode(!Defaults.todoMode.enabled); return
        case "reflow-pin": TodoManager.moveAll(); return
        default: break
        }
        if item.id.hasPrefix("layout:") { WorkspaceStore.shared.runLayout(named:String(item.id.dropFirst(7))); return }
        if item.id.hasPrefix("custom:") {
            let name = String(item.id.dropFirst(7))
            if let supplied, let screen { WorkspaceStore.shared.runCustom(named:name,window:supplied,screen:screen) }
            else { WorkspaceStore.shared.runCustom(named:name) }
            return
        }
        if item.id.hasPrefix("unstash") || (item.id.contains("stash") && !item.id.hasPrefix("stash-")) {
            if !PaneExtras.shared.run(item.id,window:supplied) { NSSound.beep() }
            return
        }
        let target = supplied ?? AccessibilityElement.getFocusedWindowElement()
        if target == nil && !["tile-all","tile-columns","tile-rows"].contains(item.id) {
            NSSound.beep()
            return
        }
        if let w = target {
            guard let pid = w.pid, pid != getpid(), let app = NSRunningApplication(processIdentifier:pid),
                  let bundle = app.bundleIdentifier, AppControlAccess.mayControl(bundleIdentifier:bundle),
                  Defaults.disabledApps.typedValue?.contains(bundle) != true,
                  w.isWindow == true else { NSSound.beep(); return }
            switch item.id {
            case "fullscreen": w.axElement.setValue(.init(rawValue:"AXFullScreen"),w.isFullScreen != true); return
            case "minimize": w.axElement.setValue(.minimized,true); return
            case "hide-app": app.hide(); return
            case "quit-app": app.terminate(); return
            case "close":
                if let button = w.axElement.getValue(.closeButton), CFGetTypeID(button) == AXUIElementGetTypeID() {
                    AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
                }
                return
            default: break
            }
        }
        if let action = item.action {
            let parameters = ExecutionParameters(action, screen:action.classification == .display ? nil : screen, windowElement:target, windowId:target?.windowId, source:source)
            NotificationCenter.default.post(name:action.notificationName, object:parameters)
        } else if PaneExtras.shared.run(item.id,window:target) { last = item }
        else { NSSound.beep() }
    }
}
