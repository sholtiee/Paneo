/// AppDelegate.swift

import Cocoa
import Sparkle
import os.log

@main
class AppDelegate: NSObject, NSApplicationDelegate {

    private let accessibilityAuthorization = AccessibilityAuthorization()
    private let statusItem = RectangleStatusItem.instance
    static let windowHistory = WindowHistory()
    var updaterController: SPUStandardUpdaterController!
    var hasPendingUpdate = false {
        didSet {
            Notification.Name.updateAvailability.post()
        }
    }

    private var shortcutManager: ShortcutManager!
    private var windowManager: WindowManager!
    private var applicationToggle: ApplicationToggle!
    private var windowCalculationFactory: WindowCalculationFactory!
    private var snappingManager: SnappingManager!
    private var stackBadgeManager: StackBadgeManager!
    private var titleBarManager: TitleBarManager!
    private var greenButtonManager: GreenButtonManager!
    private var newWindowActionManager: NewWindowActionManager!

    private var settingsWindowController: NSWindowController?

    private var prevActiveAppObservation: NSKeyValueObservation?
    private var prevActiveApp: NSRunningApplication?
    var panePreviousApp: NSRunningApplication? { prevActiveApp }
    private var checkTimer: Timer?
    private var previousScreens = NSScreen.screens.count
    private var waitingForAccess = true
    private var conflict = false
    private var access = false

    func setIgnored(_ id:String,_ ignored:Bool) {
        if ignored { applicationToggle?.disableApp(appBundleId:id) }
        else { applicationToggle?.enableApp(appBundleId:id) }
    }

    @MainActor private func startIfReady() {
        let trusted = AXIsProcessTrusted()
        let otherRunning = PaneoAccess.conflict()
        let changed = access != trusted || conflict != otherRunning
        access = trusted
        conflict = otherRunning
        if changed { NotificationCenter.default.post(name:.paneoStatus,object:nil) }
        if !waitingForAccess && (!trusted || otherRunning) {
            waitingForAccess = true
            PaneCommands.shared.stop()
            WindowAnimator.shared.cancel()
            MapPanel.shared.dismiss()
            shortcutManager?.setWindowControlPaused(true)
            applicationToggle?.paused = true
            snappingManager?.paused = true
            greenButtonManager?.paused = true
            titleBarManager?.paused = true
            stackBadgeManager?.paused = true
            newWindowActionManager = nil
            LayoutHelperManager.setPaused(true)
            TodoManager.stopDisplayReflow()
            statusItem.statusMenu = unauthorizedMenu
            return
        }
        guard trusted, !otherRunning, waitingForAccess else { return }
        waitingForAccess = false
        if let shortcutManager {
            applicationToggle.paused = false
            applicationToggle.reloadFromDefaults()
            shortcutManager.setWindowControlPaused(false)
            snappingManager.paused = false
            greenButtonManager.paused = false
            titleBarManager.paused = false
            stackBadgeManager.paused = false
            newWindowActionManager = NewWindowActionManager()
            LayoutHelperManager.setPaused(false)
            TodoManager.startReflowOnDisplayChanges()
        } else {
            accessibilityTrusted()
        }
        PaneCommands.shared.start()
        self.statusItem.statusMenu = mainStatusMenu
        NotificationCenter.default.post(name:.paneoStatus,object:nil)
    }
    func applicationWillTerminate(_ notification: Notification) {
        checkTimer?.invalidate()
        PaneCommands.shared.stop()
        MapPanel.shared.dismiss()
        AppearanceProfiles.shared.stop()
        WallpaperCoordinator.shared.stop()
        DesktopSettingsStore.shared.cancel()
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        let oldCount = previousScreens
        previousScreens = NSScreen.screens.count
        MapPanel.shared.dismiss()
        guard oldCount > previousScreens, previousScreens > 0, UserDefaults.standard.bool(forKey:"recoverOnDisconnect") else { return }
        let count = previousScreens
        DispatchQueue.main.asyncAfter(deadline:.now()+0.85) {
            guard PaneCommands.shared.running, NSScreen.screens.count == count else { return }
            PaneHistory.shared.recover()
        }
    }

    @MainActor @objc func showMap() { MapPanel.shared.show() }
    @MainActor @objc func runPinned(_ sender:NSMenuItem) {
        guard let item = sender.representedObject as? PaneCommand else { return }
        PaneCommands.shared.run(item)
    }

    @MainActor @objc private func openWallpapers() {
        openPreferences(self)
        DispatchQueue.main.async { Notification.Name.paneoSection.post(object: PaneSection.wallpapers) }
    }
    @MainActor @objc private func useProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { AppearanceProfiles.shared.apply(id) }
    }
    @MainActor @objc private func pauseWallpapers() { WallpaperCoordinator.shared.togglePause() }
    @MainActor @objc private func restoreWallpaper() { WallpaperCoordinator.shared.clearAll() }

    @MainActor private func addWallpaperItems(_ menu: NSMenu) {
        for old in menu.items.filter({ $0.tag == 7106 }) { menu.removeItem(old) }
        let service = WallpaperCoordinator.shared
        let group = NSMenuItem(title: PaneSection.wallpapers.name, action: nil, keyEquivalent: "")
        group.tag = 7106
        group.image = NSImage(systemSymbolName: PaneSection.wallpapers.icon, accessibilityDescription: nil)
        let submenu = NSMenu(title: group.title)
        func add(_ name: String, _ action: Selector) {
            submenu.addItem(withTitle:name,action:action,keyEquivalent:"").target = self
        }
        add(paneText("Choose wallpaper…","Выбрать обои…"),#selector(openWallpapers))
        if !service.library.targets.isEmpty {
            add(service.paused ? paneText("Resume","Продолжить") : paneText("Pause","Приостановить"),#selector(pauseWallpapers))
            add(paneText("Restore original background","Вернуть прежний фон"),#selector(restoreWallpaper))
        }
        let profiles = AppearanceProfiles.shared.profiles
        if !profiles.isEmpty {
            let item = NSMenuItem(title: PaneSection.profiles.name, action: nil, keyEquivalent: "")
            let choices = NSMenu(title: item.title)
            for profile in profiles {
                let action = choices.addItem(withTitle: profile.title, action: #selector(useProfile(_:)), keyEquivalent: "")
                action.target = self
                action.representedObject = profile.id
            }
            item.submenu = choices
            submenu.addItem(item)
        }
        group.submenu = submenu
        menu.insertItem(group,at:min(1,menu.numberOfItems))
    }

    @MainActor private func addPaneoItems(_ menu:NSMenu) {
        for old in menu.items.filter({ $0.tag == 7105 }) { menu.removeItem(old) }
        let map = NSMenuItem(title:paneText("Open Paneo Map","Открыть карту Paneo"),action:#selector(showMap),keyEquivalent:"")
        map.image = NSImage(systemSymbolName:"macwindow.on.rectangle",accessibilityDescription:nil)
        map.target = self; map.tag = 7105
        menu.insertItem(map,at:0)
        var next = 1
        for cmd in PaneCommands.shared.favorites.prefix(12) {
            let item = NSMenuItem(title:cmd.title,action:#selector(runPinned(_:)),keyEquivalent:"")
            item.target = self
            item.tag = 7105
            item.image = cmd.action?.image ?? NSImage(systemSymbolName:cmd.symbol,accessibilityDescription:nil)
            item.representedObject = cmd
            if cmd.id == "undo" { item.isEnabled = PaneHistory.shared.canUndo }
            if cmd.id == "redo" { item.isEnabled = PaneHistory.shared.canRedo }
            menu.insertItem(item,at:next);next += 1
        }
        let separator = NSMenuItem.separator()
        separator.tag = 7105
        menu.insertItem(separator,at:next)
    }
    private var additionalSizeMenuItems: [NSMenuItem] = []
    private var dynamicMenuItemCount: Int = 0
    private let appNotAllowedMenuItem = NSMenuItem(title: String(localized: "Window Information Inaccessible"), action: #selector(showAppNotAllowed), keyEquivalent: "")
    private let appNotAllowedSeparator = NSMenuItem.separator()

    @IBOutlet weak var mainStatusMenu: NSMenu!
    @IBOutlet weak var unauthorizedMenu: NSMenu!
    @IBOutlet weak var ignoreMenuItem: NSMenuItem!
    @IBOutlet weak var viewLoggingMenuItem: NSMenuItem!
    @IBOutlet weak var updatesMenuItem: NSMenuItem!
    @IBOutlet weak var quitMenuItem: NSMenuItem!

    static var instance: AppDelegate {
        NSApp.delegate as! AppDelegate
    }

    func applicationDidFinishLaunching(_ aNotification: Notification) {
        guard NSClassFromString("XCTestCase") == nil, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--paneo-preview") {
            startDesktopPreview()
            return
        }
        #endif
        DesktopSettingsStore.shared.start()
        WallpaperCoordinator.shared.start()
        AppearanceProfiles.shared.start()
        Defaults.loadFromSupportDir()
        migrateShowEighthsInMenu()

        checkVersion()
        mainStatusMenu.delegate = self
        unauthorizedMenu.delegate = self
        statusItem.refreshVisibility()
        checkLaunchOnLogin()

        let settings = NSMenuItem(title:String(localized:"Settings…"),action:#selector(openPreferences(_:)),keyEquivalent:",")
        settings.target = self
        unauthorizedMenu.insertItem(settings,at:0)
        statusItem.statusMenu = unauthorizedMenu
        if let message = unauthorizedMenu.items.first(where: { $0.action == nil && !$0.isSeparatorItem && $0 !== settings }) {
            message.title = paneText("Window control is paused","Управление окнами приостановлено")
        }
        if !Defaults.wasWelcomeDisplayed.enabled {
            Defaults.alternateDefaultShortcuts.enabled = true
            Defaults.subsequentExecutionMode.value = .acrossMonitor
            Defaults.wasWelcomeDisplayed.enabled = true
            DispatchQueue.main.async { self.openPreferences(self) }
        }
        startIfReady()
        checkTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.startIfReady() }
        }
        checkTimer?.tolerance = 0.5
        mainStatusMenu.autoenablesItems = false
        addMenuIcons()
        addAppNotAllowedMenuItem()
        addWindowActionMenuItems()

        NotificationCenter.default.addObserver(self, selector: #selector(rebuildMenu), name: .showAdditionalSizesInMenuChanged, object: nil)

        if Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
           Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil {
            updaterController = SPUStandardUpdaterController(updaterDelegate: nil, userDriverDelegate: self)
        } else {
            updatesMenuItem.isHidden = true
        }

        checkAutoCheckForUpdates()

        Notification.Name.configImported.onPost(using: { _ in
            self.checkAutoCheckForUpdates()
            self.statusItem.refreshVisibility()
            self.reloadWindowManagementAfterImport()
        })

        Notification.Name.todoMenuToggled.onPost(using: { _ in
            if !self.waitingForAccess { self.initializeTodo(false) }
        })

        prevActiveAppObservation = NSWorkspace.shared.observe(\.frontmostApplication, options: .old) { workspace, change in
            self.prevActiveApp = change.oldValue ?? nil
        }
    }

    func checkVersion() {
        let currentVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        if Defaults.lastVersion.value == nil { Defaults.installVersion.value = currentVersion }
        MASShortcutMigration.syncRenamedSideShortcutAliases()

        Defaults.lastVersion.value = currentVersion
    }

    func applicationWillBecomeActive(_ notification: Notification) {
        Notification.Name.appWillBecomeActive.post()
    }

    private func addMenuIcons() {
        guard #available(macOS 11, *) else { return }
        for item in mainStatusMenu.items {
            switch item.action {
            case #selector(openPreferences):
                item.image = NSImage(systemSymbolName: "gear", accessibilityDescription: nil)
            case #selector(viewLogging):
                item.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
            case #selector(checkForUpdates):
                item.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
            default:
                break
            }
        }
    }

    private func addAppNotAllowedMenuItem() {
        appNotAllowedMenuItem.target = self
        if #available(macOS 11, *) {
            appNotAllowedMenuItem.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        }
        if #available(macOS 27.0, *) {
            appNotAllowedMenuItem.preferredImageVisibility = .visible
        }
        appNotAllowedMenuItem.isHidden = true
        appNotAllowedSeparator.isHidden = true
        mainStatusMenu.insertItem(appNotAllowedMenuItem, at: 0)
        mainStatusMenu.insertItem(appNotAllowedSeparator, at: 1)
    }

    @objc private func showAppNotAllowed(sender: NSMenuItem) {
        guard let app = sender.representedObject as? NSRunningApplication else { return }
        AppControlAccess.showNotAllowedAlert(for: app)
    }

    func checkAutoCheckForUpdates() {
        updaterController?.updater.automaticallyChecksForUpdates = Defaults.SUEnableAutomaticChecks.enabled
    }

    func reloadWindowManagementAfterImport() {
        // Preferences can import before Accessibility is granted. The managers
        // will read those settings when accessibilityTrusted() creates them.
        guard !waitingForAccess, let applicationToggle, let shortcutManager, let snappingManager else { return }
        applicationToggle.reloadFromDefaults()
        shortcutManager.reloadFromDefaults()
        snappingManager.reloadFromDefaults()
        LayoutHelperManager.refreshMonitoring()
        initializeTodo(false)
    }

    /// The first provider with a delegate handles a move, so fitting beside a snapped window
    /// takes priority over cooperative resize moving the neighbor.
    static func moveDelegateProviders() -> [WindowManagerDelegateProvider] {
        [SnappedWindowFitProvider(), CooperativeResizeDelegateProvider(windowHistory: windowHistory)]
    }

    func accessibilityTrusted() {
        self.windowCalculationFactory = WindowCalculationFactory()
        self.windowManager = WindowManager(delegateProviders: Self.moveDelegateProviders())
        self.shortcutManager = ShortcutManager(windowManager: windowManager)
        self.applicationToggle = ApplicationToggle(shortcutManager: shortcutManager)
        self.snappingManager = SnappingManager()
        LayoutHelperManager.refreshMonitoring()
        self.stackBadgeManager = StackBadgeManager()
        self.titleBarManager = TitleBarManager()
        self.greenButtonManager = GreenButtonManager()
        self.newWindowActionManager = NewWindowActionManager()
        self.initializeTodo()

    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if Defaults.relaunchOpensMenu.enabled {
            statusItem.openMenu()
        } else {
            openPreferences(sender)
        }
        return true
    }

    @IBAction func openPreferences(_ sender: Any) {
        if settingsWindowController == nil {
            let controller = SettingsWindowController()
            controller.onClose = { [weak self] in self?.settingsWindowController = nil }
            settingsWindowController = controller
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindowController?.showWindow(self)
    }

    @IBAction func showAbout(_ sender: Any) {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(sender)
    }

    @IBAction func viewLogging(_ sender: Any) {
        Logger.showLogging(sender: sender)
    }

    @IBAction func ignoreFrontMostApp(_ sender: NSMenuItem) {
        if sender.state == .on {
            applicationToggle.enableApp()
        } else {
            applicationToggle.disableApp()
        }
    }

    @IBAction func checkForUpdates(_ sender: Any) {
        updaterController?.checkForUpdates(sender)
    }

    @MainActor @IBAction func authorizeAccessibility(_ sender: Any) {
        guard !AXIsProcessTrusted() else { openPreferences(sender); return }
        accessibilityAuthorization.checkAccessibility { [weak self] in self?.startIfReady() }
    }

    private func checkLaunchOnLogin() {
        if Defaults.launchOnLogin.enabled, !LaunchOnLogin.isEnabled {
            LaunchOnLogin.isEnabled = true
        }
    }

}

extension AppDelegate: NSMenuDelegate {

    @MainActor func menuWillOpen(_ menu: NSMenu) {
        if menu == unauthorizedMenu {
            addWallpaperItems(menu)
            return
        }
        if menu != mainStatusMenu {
            updateWindowActionMenuItems(menu: menu)
            updateTodoModeMenuItems(menu: menu)
            return
        }

        PaneMenuOptions.shared.restore()
        addPaneoItems(menu)
        addWallpaperItems(menu)
        let appNotAllowed = AppControlAccess.frontmostAppNotAllowed()
        appNotAllowedMenuItem.representedObject = appNotAllowed
        appNotAllowedMenuItem.isHidden = appNotAllowed == nil
        appNotAllowedSeparator.isHidden = appNotAllowed == nil

        if let frontAppName = ApplicationToggle.frontAppName {
            let ignoreString = String(localized: "Ignore frontmost.app")
            ignoreMenuItem.title = ignoreString.replacingOccurrences(of: "frontmost.app", with: frontAppName)
            ignoreMenuItem.state = ApplicationToggle.shortcutsDisabled ? .on : .off
            ignoreMenuItem.isHidden = false
        } else {
            ignoreMenuItem.isHidden = true
        }

        updateWindowActionMenuItems(menu: menu)
        updateTodoModeMenuItems(menu: menu)
        PaneMenuOptions.shared.apply(to:menu)

        viewLoggingMenuItem.keyEquivalentModifierMask = .option
        quitMenuItem.keyEquivalent = "q"
        quitMenuItem.keyEquivalentModifierMask = .command
    }

    private func updateWindowActionMenuItems(menu: NSMenu) {
        let frontmostWindow = NSWorkspace.shared.frontmostApplication
        let screenCount = NSScreen.screens.count
        let isPortrait = NSScreen.main?.frame.isLandscape == false

        for menuItem in menu.items {
            guard let windowAction = menuItem.representedObject as? WindowAction else { continue }

            menuItem.image = windowAction.image.copy() as? NSImage
            menuItem.image?.size = NSSize(width: 18, height: 12)

            if isPortrait && windowAction.classification == .thirds {
                menuItem.image = menuItem.image?.rotated(by: 270)
                menuItem.image?.isTemplate = true
            }

            if !ApplicationToggle.shortcutsDisabled {
                if let fullKeyEquivalent = shortcutManager.getKeyEquivalent(action: windowAction),
                    let keyEquivalent = fullKeyEquivalent.0?.lowercased() {
                    menuItem.keyEquivalent = keyEquivalent
                    menuItem.keyEquivalentModifierMask = fullKeyEquivalent.1
                }
            }
            menuItem.isEnabled = frontmostWindow != nil
            if windowAction == .nextDisplay || windowAction == .previousDisplay {
                menuItem.isHidden = screenCount == 1 || Defaults.combinedDisplayMode.userEnabled
            }
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        for menuItem in menu.items {

            menuItem.keyEquivalent = ""
            menuItem.keyEquivalentModifierMask = NSEvent.ModifierFlags()

            menuItem.isEnabled = true
        }
    }

    @objc func executeMenuWindowAction(sender: NSMenuItem) {
        guard let windowAction = sender.representedObject as? WindowAction else { return }
        windowAction.postMenu()
    }

    func addWindowActionMenuItems(showAdditional: Bool = Defaults.showAdditionalSizesInMenu.userEnabled,
                                  showAllActions: Bool = Defaults.showAllActionsInMenu.userEnabled) {
        let additionalSizeCategories: Set<WindowActionCategory> = [.eighths, .ninths, .twelfths, .sixteenths, .tiling]
        let submenuOnlyWhenAdditional: Set<WindowActionCategory> = [.thirds, .size]
        let firstIndex = mainStatusMenu.index(of: appNotAllowedSeparator) + 1
        var menuIndex = firstIndex
        var categoryMenus: [CategoryMenu] = []
        for action in WindowAction.active {
            guard !action.excludedFromMenu, let displayName = action.displayName else { continue }
            let newMenuItem = NSMenuItem(title: displayName, action: #selector(executeMenuWindowAction), keyEquivalent: "")
            newMenuItem.representedObject = action
            if #available(macOS 27.0, *) {
                newMenuItem.preferredImageVisibility = .visible
            }
            if !showAllActions, let category = action.category {
                // When additional sizes are off, keep Thirds and Size as flat items
                if submenuOnlyWhenAdditional.contains(category) && !showAdditional {
                    // Fall through to flat item handling below
                } else {
                    if menuIndex != firstIndex && action.firstInGroup {
                        let menu = NSMenu(title: category.displayName)
                        menu.autoenablesItems = false
                        categoryMenus.append(CategoryMenu(menu: menu, category: category))
                    }
                    categoryMenus.last?.menu.addItem(newMenuItem)
                    continue
                }
            }

            // Flat item - suppress extra separator for almostMaximize when Size is not a submenu
            let showSeparator = action.firstInGroup && !(action == .almostMaximize && !showAdditional)
            if menuIndex != firstIndex && showSeparator {
                mainStatusMenu.insertItem(NSMenuItem.separator(), at: menuIndex)
                menuIndex += 1
            }
            mainStatusMenu.insertItem(newMenuItem, at: menuIndex)
            menuIndex += 1
        }

        if !categoryMenus.isEmpty {
            mainStatusMenu.insertItem(NSMenuItem.separator(), at: menuIndex)
            menuIndex += 1

            let sortedCategoryMenus = categoryMenus.sorted { $0.category.menuOrder < $1.category.menuOrder }
            for categoryMenu in sortedCategoryMenus {
                categoryMenu.menu.delegate = self
                let menuMenuItem = NSMenuItem(title: categoryMenu.category.displayName, action: nil, keyEquivalent: "")
                if additionalSizeCategories.contains(categoryMenu.category) {
                    menuMenuItem.isHidden = !showAdditional
                    additionalSizeMenuItems.append(menuMenuItem)
                }
                mainStatusMenu.insertItem(menuMenuItem, at: menuIndex)
                mainStatusMenu.setSubmenu(categoryMenu.menu, for: menuMenuItem)
                menuIndex += 1
            }
        }

        mainStatusMenu.insertItem(NSMenuItem.separator(), at: menuIndex)

        menuIndex += 1
        addTodoModeMenuItems(startingIndex: menuIndex)
        // Track total dynamic items: window actions + separators + todo items (4 items + 1 separator)
        dynamicMenuItemCount = menuIndex - firstIndex + 5
    }

    @objc func rebuildMenu() {
        // Remove all dynamically added items
        let firstIndex = mainStatusMenu.index(of: appNotAllowedSeparator) + 1
        for _ in 0..<dynamicMenuItemCount {
            mainStatusMenu.removeItem(at: firstIndex)
        }
        dynamicMenuItemCount = 0
        additionalSizeMenuItems.removeAll()
        addWindowActionMenuItems()
    }

    private func migrateShowEighthsInMenu() {
        let oldKey = "showEighthsInMenu"
        let oldValue = UserDefaults.standard.integer(forKey: oldKey)
        if oldValue != 0 && Defaults.showAdditionalSizesInMenu.notSet {
            Defaults.showAdditionalSizesInMenu.enabled = (oldValue == 1)
        }
    }

    struct CategoryMenu {
        let menu: NSMenu
        let category: WindowActionCategory
    }

}

// todo mode
extension AppDelegate {
    func initializeTodo(_ bringToFront: Bool = true) {
        self.showHideTodoMenuItems()
        guard !waitingForAccess, AXIsProcessTrusted() else { return }
        TodoManager.registerUnregisterToggleShortcut()
        TodoManager.registerUnregisterReflowShortcut()
        TodoManager.startReflowOnDisplayChanges()
        TodoManager.moveAllIfNeeded(bringToFront)
    }

    enum TodoItem {
        case mode, app, reflow, separator, window

        var tag: Int {
            switch self {
            case .mode: return 101
            case .app: return 102
            case .reflow: return 103
            case .separator: return 104
            case .window: return 105
            }
        }

        static let tags = [101, 102, 103, 104, 105]
    }

    private func addTodoModeMenuItems(startingIndex: Int) {
        var menuIndex = startingIndex

        let todoModeItemTitle = String(localized: "Enable Todo Mode")
        let todoModeMenuItem = NSMenuItem(title: todoModeItemTitle, action: #selector(toggleTodoMode), keyEquivalent: "")
        todoModeMenuItem.tag = TodoItem.mode.tag
        todoModeMenuItem.target = self
        mainStatusMenu.insertItem(todoModeMenuItem, at: menuIndex)
        menuIndex += 1

        let todoAppItemTitle = String(localized: "Use frontmost.app as Todo App")
        let todoAppMenuItem = NSMenuItem(title: todoAppItemTitle, action: #selector(setTodoApp), keyEquivalent: "")
        todoAppMenuItem.tag = TodoItem.app.tag
        mainStatusMenu.insertItem(todoAppMenuItem, at: menuIndex)
        menuIndex += 1

        let todoWindowItemTitle = String(localized: "Use as Todo Window")
        let todoWindowMenuItem = NSMenuItem(title: todoWindowItemTitle, action: #selector(setTodoWindow), keyEquivalent: "")
        todoWindowMenuItem.tag = TodoItem.window.tag
        mainStatusMenu.insertItem(todoWindowMenuItem, at: menuIndex)
        menuIndex += 1

        let todoReflowItemTitle = String(localized: "Reflow Todo")
        let todoReflowItem = NSMenuItem(title: todoReflowItemTitle, action: #selector(todoReflow), keyEquivalent: "")
        todoReflowItem.tag = TodoItem.reflow.tag
        mainStatusMenu.insertItem(todoReflowItem, at: menuIndex)
        menuIndex += 1

        let separator = NSMenuItem.separator()
        separator.tag = TodoItem.separator.tag
        mainStatusMenu.insertItem(separator, at: menuIndex)

        showHideTodoMenuItems()
    }

    private func showHideTodoMenuItems() {
        for item in mainStatusMenu.items {
            if TodoItem.tags.contains(item.tag) {
                item.isHidden = !Defaults.todo.userEnabled
            }
        }
    }

    @objc func toggleTodoMode(_ sender: NSMenuItem) {
        let enabled = sender.state == .off
        TodoManager.setTodoMode(enabled)
    }

    @objc func setTodoApp(_ sender: NSMenuItem) {
        applicationToggle.setTodoApp()
        TodoManager.moveAllIfNeeded()
    }

    @objc func todoReflow(_ sender: NSMenuItem) {
        TodoManager.moveAll()
    }

    @objc func setTodoWindow(_ sender: NSMenuItem) {
        TodoManager.resetTodoWindow()
        TodoManager.moveAllIfNeeded()
    }

    private func updateTodoModeMenuItems(menu: NSMenu) {
        guard Defaults.todo.userEnabled,
              let todoAppMenuItem = menu.item(withTag: TodoItem.app.tag),
              let todoModeMenuItem = menu.item(withTag: TodoItem.mode.tag),
              let todoReflowMenuItem = menu.item(withTag: TodoItem.reflow.tag),
              let todoWindowMenuItem = menu.item(withTag: TodoItem.window.tag)
        else {
            return
        }

        if let frontAppName = ApplicationToggle.frontAppName {
            let appString = String(localized: "Use frontmost.app as Todo App")
            todoAppMenuItem.title = appString.replacingOccurrences(
                of: "frontmost.app", with: frontAppName)
            todoAppMenuItem.isEnabled = !applicationToggle.todoAppIsActive()
            todoAppMenuItem.state = applicationToggle.todoAppIsActive() ? .on : .off
            todoAppMenuItem.isHidden = false
        } else {
            todoAppMenuItem.isHidden = true
        }

        todoModeMenuItem.state = Defaults.todoMode.enabled ? .on : .off

        if let fullKeyEquivalent = TodoManager.getToggleKeyDisplay(),
            let keyEquivalent = fullKeyEquivalent.0?.lowercased() {
            todoModeMenuItem.keyEquivalent = keyEquivalent
            todoModeMenuItem.keyEquivalentModifierMask = fullKeyEquivalent.1
        }

        if let fullKeyEquivalent = TodoManager.getReflowKeyDisplay(),
            let keyEquivalent = fullKeyEquivalent.0?.lowercased() {
            todoReflowMenuItem.keyEquivalent = keyEquivalent
            todoReflowMenuItem.keyEquivalentModifierMask = fullKeyEquivalent.1
        }

        todoReflowMenuItem.isEnabled = Defaults.todoMode.enabled

        todoWindowMenuItem.isHidden = !applicationToggle.todoAppIsActive() || TodoManager.isTodoWindowFront()
    }
}

extension AppDelegate: NSWindowDelegate {

    func windowWillClose(_ notification: Notification) {
        NSApp.abortModal()
    }

}

extension AppDelegate: SPUStandardUserDriverDelegate {

    var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        if immediateFocus {
            return true
        }

        self.hasPendingUpdate = true
        updatesMenuItem.title = String(localized: "Update Available…")
        return false
    }

    func standardUserDriverWillFinishUpdateSession() {
        self.hasPendingUpdate = false
        updatesMenuItem.title = String(localized: "Check for Updates…")
    }
}
