/// AppSettingsViewModel.swift

import SwiftUI
import AppKit

@Observable
final class AppSettingsViewModel {
    // MARK: - General Settings
     var launchOnLogin: Bool {
        didSet {
            LaunchOnLogin.isEnabled = launchOnLogin
            Defaults.launchOnLogin.enabled = launchOnLogin
        }
    }

     var hideMenuBarIcon: Bool {
        didSet {
            Defaults.hideMenuBarIcon.enabled = hideMenuBarIcon
            RectangleStatusItem.instance.refreshVisibility()
        }
    }

     var checkForUpdatesAutomatically: Bool {
        didSet {
            AppDelegate.instance.updaterController?.updater.automaticallyChecksForUpdates = checkForUpdatesAutomatically
        }
    }

     var hasPendingUpdate: Bool = false
     var versionString: String = ""

     var allowAnyShortcut: Bool {
        didSet {
            Defaults.allowAnyShortcut.enabled = allowAnyShortcut
            Notification.Name.allowAnyShortcut.post(object: allowAnyShortcut)
        }
    }

    // MARK: - Initialization
    init() {
        self.launchOnLogin = Defaults.launchOnLogin.enabled
        self.hideMenuBarIcon = Defaults.hideMenuBarIcon.enabled
        self.checkForUpdatesAutomatically = AppDelegate.instance.updaterController?.updater.automaticallyChecksForUpdates ?? false
        self.hasPendingUpdate = AppDelegate.instance.hasPendingUpdate
        self.allowAnyShortcut = Defaults.allowAnyShortcut.enabled

        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        self.versionString = "v\(appVersion) (\(build))"

        setupObservers()
    }

    private func setupObservers() {
        Notification.Name.menuBarIconHidden.onPost { [weak self] _ in
            self?.hideMenuBarIcon = true
        }

        Notification.Name.updateAvailability.onPost { [weak self] _ in
            self?.hasPendingUpdate = AppDelegate.instance.hasPendingUpdate
        }

        Notification.Name.configImported.onPost { [weak self] _ in
            self?.reloadFromDefaults()
        }
    }

    func reloadFromDefaults() {
        self.launchOnLogin = Defaults.launchOnLogin.enabled
        self.hideMenuBarIcon = Defaults.hideMenuBarIcon.enabled
        self.allowAnyShortcut = Defaults.allowAnyShortcut.enabled
    }

    func checkForUpdates() {
        AppDelegate.instance.updaterController?.checkForUpdates(nil)
    }

    @MainActor func restoreDefaults() {
        let currentDefaults = Defaults.alternateDefaultShortcuts.enabled ? "Paneo" : "Spectacle"
        let defaultShortcutsTitle = String(localized: "Default Shortcuts")
        let currentlyUsingText = String(localized: "Currently using: ")
        let cancelText = String(localized: "Cancel")

        let response = AlertUtil.threeButtonAlert(question: defaultShortcutsTitle, text: currentlyUsingText + currentDefaults, buttonOneText: "Paneo", buttonTwoText: "Spectacle", buttonThreeText: cancelText)
        if response == .alertThirdButtonReturn { return }

        let rectangleDefaults = (response == .alertFirstButtonReturn)
        WindowAction.active.forEach { UserDefaults.standard.removeObject(forKey: $0.name) }
        PaneConfig.resetShortcuts()
        PaneCommands.shared.refreshBindings(force: true)
        Defaults.alternateDefaultShortcuts.enabled = rectangleDefaults
        Notification.Name.changeDefaults.post()

        Defaults.portraitSnapAreas.typedValue = nil
        Defaults.landscapeSnapAreas.typedValue = nil
        Notification.Name.defaultSnapAreas.post()
    }

    func exportConfig() {
        Notification.Name.windowSnapping.post(object: false)
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.json]
        savePanel.nameFieldStringValue = "PaneoConfig"

        if savePanel.runModal() == .OK, let url = savePanel.url {
            do {
                if let jsonString = Defaults.encoded() {
                    try jsonString.write(to: url, atomically: true, encoding: .utf8)
                } else { throw CocoaError(.fileWriteUnknown) }
            } catch {
                AlertUtil.oneButtonAlert(question: paneText("Export failed", "Ошибка экспорта"), text: error.localizedDescription)
            }
        }
        Notification.Name.windowSnapping.post(object: true)
    }

    @MainActor func importConfig() {
        Notification.Name.windowSnapping.post(object: false)
        defer { Notification.Name.windowSnapping.post(object: true) }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let config = Defaults.readConfig(fileUrl: url) else {
            AlertUtil.oneButtonAlert(
                question: paneText("Could not import settings", "Не удалось импортировать настройки"),
                text: paneText("Choose a valid Paneo or Rectangle configuration up to 1 MB. Import layouts separately in Layouts.",
                               "Выберите файл настроек Paneo или Rectangle до 1 МБ. Раскладки импортируются отдельно."))
            return
        }
        let choice = AlertUtil.threeButtonAlert(
            question: paneText("Import settings?", "Импортировать настройки?"),
            text: paneText("Both options replace standard window shortcuts. Only restore everything if you trust the file: it can enable gestures, app actions, recovery, startup, extended shortcuts and simulated Space keys.",
                           "Оба варианта заменят стандартные сочетания клавиш. Полный импорт из доверенного файла может включить жесты, действия с приложениями, восстановление окон, автозапуск, дополнительные сочетания и имитацию клавиш рабочих столов."),
            buttonOneText: paneText("Settings only", "Только настройки"),
            buttonTwoText: paneText("Trust & restore all", "Доверять и восстановить всё"),
            buttonThreeText: paneText("Cancel", "Отмена"))
        guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
        let active = choice == .alertSecondButtonReturn
        guard Defaults.applyConfig(config, active: active) else {
            AlertUtil.oneButtonAlert(question: paneText("Import failed", "Ошибка импорта"),
                                     text: paneText("Shortcut storage is unavailable.", "Сочетания клавиш недоступны."))
            return
        }
        if let value = config.paneo?.importing(active: active) {
            PaneGestures.shared.options = value.gestures
            if PaneStash.shared.items.isEmpty { PaneStash.shared.preferences = value.stash }
            PaneCommands.shared.refreshBindings(force: true)
        }
        AlertUtil.oneButtonAlert(question: paneText("Settings imported", "Настройки импортированы"),
                                 text: paneText("Relaunch Paneo to apply all changes.", "Перезапустите Paneo, чтобы применить все изменения."))
    }
}
