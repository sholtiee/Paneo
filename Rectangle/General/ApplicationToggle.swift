/// ApplicationToggle.swift

import Cocoa

class ApplicationToggle: NSObject {

    var paused = false
    private var disabledApps = Set<String>()
    public private(set) static var frontAppId: String? = Bundle.main.bundleIdentifier
    public private(set) static var frontAppName: String? = "Paneo"
    public private(set) static var shortcutsDisabled: Bool = false

    private let shortcutManager: ShortcutManager

    init(shortcutManager: ShortcutManager) {
        self.shortcutManager = shortcutManager
        super.init()
        registerFrontAppChangeNote()
        if let disabledApps = Defaults.disabledApps.typedValue {
            self.disabledApps = disabledApps
        }
        refreshFrontmostState()
        applyEnhancedUIActivationPolicy(to: NSWorkspace.shared.frontmostApplication)
    }

    public func reloadFromDefaults() {
        if let disabledApps = Defaults.disabledApps.typedValue {
            self.disabledApps = disabledApps
        } else {
            disabledApps.removeAll()
        }
        refreshFrontmostState()
    }

    private func refreshFrontmostState() {
        let front = NSWorkspace.shared.frontmostApplication
        Self.frontAppId = front?.bundleIdentifier
        Self.frontAppName = front?.localizedName
        if let id = Self.frontAppId, disabledApps.contains(id) { disableShortcuts() }
        else { enableShortcuts() }
        Notification.Name.frontAppChanged.post()
    }

    private func disableShortcuts() {
        if !Self.shortcutsDisabled {
            Self.shortcutsDisabled = true
            self.shortcutManager.unbindShortcuts()
            if !Defaults.ignoreDragSnapToo.userDisabled {
                Notification.Name.windowSnapping.post(object: false)
            }
        }
    }

    private func enableShortcuts() {
        if Self.shortcutsDisabled {
            Self.shortcutsDisabled = false
            self.shortcutManager.bindShortcuts()
            if !Defaults.ignoreDragSnapToo.userDisabled {
                Notification.Name.windowSnapping.post(object: true)
            }
        }
    }

    public func disableApp(appBundleId: String? = frontAppId) {
        if let appBundleId {
            disabledApps.insert(appBundleId)
            Defaults.disabledApps.typedValue = disabledApps
            refreshFrontmostState()
        }
    }

    public func enableApp(appBundleId: String? = frontAppId) {
        if let appBundleId {
            disabledApps.remove(appBundleId)
            Defaults.disabledApps.typedValue = disabledApps
            refreshFrontmostState()
        }
    }

    public func isDisabled(bundleId: String) -> Bool {
        return disabledApps.contains(bundleId)
    }

    private func registerFrontAppChangeNote() {
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(self.receiveFrontAppChangeNote(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    private func applyEnhancedUIActivationPolicy(to application: NSRunningApplication?) {
        guard let application else { return }
        let enhancedUI = Defaults.enhancedUI.value
        let bundleIdentifier = application.bundleIdentifier
        let builtInAssistiveTechnologyEnabled = NSWorkspace.shared.isVoiceOverEnabled
            || NSWorkspace.shared.isSwitchControlEnabled
        guard enhancedUI.disablesEnhancedUIOnApplicationActivation(
            bundleIdentifier: bundleIdentifier,
            builtInAssistiveTechnologyEnabled: builtInAssistiveTechnologyEnabled
        ) else { return }

        let activatedApplicationPid = application.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) {
            guard !self.paused, let activatedApplication = NSRunningApplication(processIdentifier: activatedApplicationPid),
                  activatedApplication.bundleIdentifier == bundleIdentifier else { return }
            AccessibilityElement(activatedApplicationPid).enhancedUserInterface = false
        }
    }

    @objc func receiveFrontAppChangeNote(_ notification: Notification) {
        guard !paused else { return }
        if let application = notification.userInfo?["NSWorkspaceApplicationKey"] as? NSRunningApplication {
            Self.frontAppId = application.bundleIdentifier
            Self.frontAppName = application.localizedName
            if let frontAppId = application.bundleIdentifier {
                if isDisabled(bundleId: frontAppId) {
                    disableShortcuts()
                } else {
                    enableShortcuts()
                }
                Notification.Name.frontAppChanged.post()
            } else {
                enableShortcuts()
            }
            applyEnhancedUIActivationPolicy(to: application)
        }
    }
}

// todo mode
extension ApplicationToggle {
    public func setTodoApp() {
        Defaults.todoApplication.value = Self.frontAppId
    }

    public func todoAppIsActive() -> Bool {
        return Defaults.todoApplication.value == Self.frontAppId
    }
}
