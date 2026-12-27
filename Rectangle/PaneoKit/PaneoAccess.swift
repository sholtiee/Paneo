import Cocoa

extension Notification.Name {
    static let paneoStatus = Self("Paneo.accessChanged")
    static let paneoSection = Self("Paneo.settingsSection")
}

@MainActor
enum PaneoAccess {
    static func conflict() -> Bool {
        ["com.knollsoft.Rectangle","com.knollsoft.Hookshot"].contains { !NSRunningApplication.runningApplications(withBundleIdentifier:$0).isEmpty }
    }
    static var hasLegacySettings: Bool { UserDefaults.standard.persistentDomain(forName:"com.knollsoft.Rectangle")?.isEmpty == false }
    static func importLegacy() -> Bool {
        guard let preferences = UserDefaults.standard.persistentDomain(forName:"com.knollsoft.Rectangle") else { return false }
        let ignored: Set<String> = ["launchOnLogin","hideMenubarIcon","SUEnableAutomaticChecks","wasWelcomeDisplayed","installVersion","lastVersion","todoMode","newWindowAction"]
        let keys = Set(Defaults.array.map(\.key) + WindowAction.active.map(\.name) + TodoManager.defaultsKeys + StackBadgeManager.defaultsKeys).subtracting(ignored)
        let values = preferences.filter { keys.contains($0.key) }
        guard !values.isEmpty else { NSSound.beep();return false }
        let alert = NSAlert()
        alert.messageText = paneText("Import Rectangle settings?","Перенести настройки Rectangle?")
        alert.informativeText = paneText("Matching settings in Paneo will be replaced. A local backup will be kept. Restart Paneo after importing.","Совпадающие настройки Paneo будут заменены. Сохраним резервную копию. После импорта перезапустите Paneo.")
        alert.addButton(withTitle:paneText("Import","Перенести"))
        alert.addButton(withTitle:paneText("Cancel","Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        if let backup = Defaults.encoded() { UserDefaults.standard.set(backup,forKey:"Paneo.preMigrationBackup") }
        values.forEach { UserDefaults.standard.set($0.value,forKey:$0.key) }
        UserDefaults.standard.set(true,forKey:"paneoDidImport")
        return true
    }
}

struct PaneLink: Equatable {
    let host: String
    let name: String
    let bundle: String?
    init?(_ url: URL) {
        guard let c = URLComponents(url:url,resolvingAgainstBaseURL:false),
              c.scheme == "paneo", c.path.isEmpty, c.port == nil, c.user == nil, c.password == nil, c.fragment == nil,
              let host = c.host, ["execute-action","execute-layout","execute-custom","execute-task"].contains(host),
              let query = c.queryItems, query.count == Set(query.map(\.name)).count,
              query.allSatisfy({ $0.name == "name" || ($0.name == "app-bundle-id" && host == "execute-task") }),
              let name = query.first(where:{ $0.name == "name" })?.value, !name.isEmpty, name.utf8.count <= 512,
              name.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        let bundle = query.first { $0.name == "app-bundle-id" }
        if let bundle {
            guard let id = bundle.value, id.range(of:"^[A-Za-z0-9.-]{1,255}$",options:.regularExpression) != nil else { return nil }
        }
        self.host = host; self.name = name; self.bundle = bundle?.value
    }
}

extension AppDelegate {
    @MainActor func application(_ application:NSApplication, open urls:[URL]) {
        guard urls.count == 1, let url = urls.first, let link = PaneLink(url),
              PaneCommands.shared.running, AXIsProcessTrusted() else { return }
        let origin = NSWorkspace.shared.frontmostApplication
        let caller = origin == .current ? panePreviousApp : origin
        let target = caller.flatMap { app -> AccessibilityElement? in
            guard let id = app.bundleIdentifier, AppControlAccess.mayControl(bundleIdentifier:id) else { return nil }
            let element = AccessibilityElement(app.processIdentifier)
            element.setMessagingTimeout(0.08)
            guard let w = element.axElement.getValue(.focusedWindow), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
            return AccessibilityElement(w as! AXUIElement)
        }
        let id = link.host == "execute-layout" ? "layout:"+link.name : link.host == "execute-custom" ? "custom:"+link.name : link.name
        func confirm(_ text:String) -> Bool {
            let alert = NSAlert()
            alert.messageText = paneText("Allow this external request?","Разрешить внешний запрос?")
            alert.informativeText = text
            alert.addButton(withTitle:paneText("Cancel","Отмена"))
            alert.addButton(withTitle:paneText("Allow","Разрешить"))
            NSApp.activate()
            return alert.runModal() == .alertSecondButtonReturn
        }
        if link.host == "execute-task" {
            guard let bundle = link.bundle ?? caller?.bundleIdentifier,
                  ["ignore-app","unignore-app"].contains(link.name), confirm(link.name + " · " + bundle) else { return }
            setIgnored(bundle, link.name == "ignore-app")
            return
        }
        guard let command = PaneCommands.shared.find(id) else { return }
        let safeDirect = command.action.map { action in
            ![WindowAction.reverseAll,.tileAll,.tileRows,.tileColumns,.cascadeAll,.cascadeActiveApp,.tileActiveApp,
              .stackAll,.leftTodo,.rightTodo,.cycleStackedWindows,.cycleStackedWindowsBackward].contains(action)
        } ?? false
        if !safeDirect {
            guard confirm(command.title + " · " + (caller?.localizedName ?? "Paneo")) else { return }
        }
        if origin == .current { caller?.activate() }
        guard target != nil || id.hasPrefix("layout:") || id == "paneo-map" || id.hasPrefix("unstash") ||
              (id.contains("stash") && !id.hasPrefix("stash-")) else { return }
        PaneCommands.shared.run(command,on:target,source:.url)
    }
}
