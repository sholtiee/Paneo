import AppKit
import Combine

@MainActor
final class DesktopSettingsStore: ObservableObject {
    static let shared = DesktopSettingsStore()
    @Published private(set) var changes: DesktopPreset = [:]
    @Published private(set) var current: DesktopPreset = [:]
    @Published private(set) var message = ""
    @Published private(set) var journal = DesktopJournal()
    @Published private(set) var seconds = 0
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: "Paneo.system.explicit")
    var trial: Bool { !journal.trial.isEmpty }
    private var timer: Timer?
    private var alert: NSAlert?
    private let backend = MacPreferences()
    private var blocked = false
    private let location = URL.applicationSupportDirectory
        .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Paneo")
        .appendingPathComponent("AppearanceJournal.json")

    private func persist(_ snapshot: DesktopJournal) throws {
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: location, options: .atomic)
    }

    func start() {
        do {
            if FileManager.default.fileExists(atPath: location.path) {
                journal = try JSONDecoder().decode(DesktopJournal.self, from: Data(contentsOf: location))
                if trial { try journal.revert(backend: backend, save: persist) }
            }
        } catch {
            blocked = true
            message = paneText("Could not recover preference history. Changes are disabled.", "Не удалось восстановить историю настроек. Изменения отключены.")
        }
        refresh()
    }

    func refresh() {
        current = DesktopPreset(uniqueKeysWithValues: DesktopOption.allCases.compactMap { option in
            guard option.available, let raw = try? backend.get(option) else { return nil }
            return (option,raw)
        })
    }

    func setEnabled(_ value: Bool) {
        if !value { cancel(); changes.removeAll() }
        enabled = value
        UserDefaults.standard.set(value, forKey: "Paneo.system.explicit")
    }

    func value(_ option: DesktopOption) -> Any {
        (try? (changes[option] ?? current[option])?.decode()) ?? option.fallback
    }

    func edit(_ option: DesktopOption, _ value: Any) {
        guard option.accepts(value), let saved = try? SavedSetting(value) else { return }
        changes[option] = current[option] == saved ? nil : saved
    }

    func snapshot() -> DesktopPreset {
        // Only settings deliberately selected in Paneo, never an entire user preferences domain.
        var result = journal.original.mapValues(\.written)
        for key in Array(result.keys) where current[key] != result[key] { result[key] = nil }
        return result.merging(changes) { _, staged in staged }
    }

    func applyPreset(_ preset: DesktopPreset) {
        guard enabled, !blocked, !trial, !preset.isEmpty else { return }
        do {
            try journal.preview(preset, backend: backend, save: persist)
            message = paneText("Saved. Dock or Finder may need to reload before changes appear.",
                               "Сохранено. Изменения могут появиться после перезапуска Dock или Finder.")
            changes = [:]
            refresh()
            if trial { showConfirmation() }
        } catch {
            message = paneText("macOS did not accept all changes. Check the original values.",
                               "macOS не приняла все изменения. Проверьте исходные значения.")
            refresh()
        }
    }

    func discard() { changes = [:]; refresh() }
    func restore() {
        endPrompt()
        do {
            try journal.revert(all: true, backend: backend, save: persist)
            message = paneText("Restored preferences still managed by Paneo.", "Восстановлены настройки, которыми всё ещё управляет Paneo.")
            discard()
        } catch { message = error.localizedDescription }
    }

    func cancel() {
        guard trial else { return }
        endPrompt()
        do {
            try journal.revert(backend: backend, save: persist)
            message = paneText("Changes reverted.", "Изменения отменены.")
            refresh()
        } catch { message = error.localizedDescription }
    }

    private func endPrompt() {
        timer?.invalidate()
        timer = nil
        if let alert {
            self.alert = nil
            if let parent = alert.window.sheetParent { parent.endSheet(alert.window, returnCode: .abort) }
            if NSApp.modalWindow === alert.window { NSApp.abortModal() }
            alert.window.orderOut(nil)
        }
        seconds = 0
    }

    private func showConfirmation() {
        seconds = 15
        let box = NSAlert()
        box.messageText = paneText("Keep these system settings?", "Сохранить параметры системы?")
        let description = journal.trial.keys.map(\.name).sorted().joined(separator: ", ")
        let note = paneText("Settings will be restored automatically in", "Автоматическая отмена через")
        box.informativeText = "\(description)\n\n\(note) 15 \(paneText("seconds","секунд"))."
        box.addButton(withTitle: paneText("Keep", "Сохранить"))
        box.addButton(withTitle: paneText("Undo", "Отменить"))
        box.buttons[1].keyEquivalent = "\u{1b}"
        alert = box
        let deadline = Date().addingTimeInterval(15)
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self,weak box] _ in
            MainActor.assumeIsolated {
                guard let self, let box, self.alert === box else { return }
                self.seconds = max(0,Int(ceil(deadline.timeIntervalSinceNow)))
                if self.seconds == 0 { self.cancel() }
                else { box.buttons[1].title = "\(paneText("Undo","Отменить")) (\(self.seconds))" }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self,weak box] response in
            guard let self, let box, self.alert === box else { return }
            if response == .alertFirstButtonReturn {
                do {
                    try self.journal.confirm(save: self.persist)
                    self.endPrompt()
                } catch { self.cancel() }
            } else { self.cancel() }
        }
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            box.beginSheetModal(for: window, completionHandler: finish)
        } else {
            NSApp.activate()
            finish(box.runModal())
        }
    }
}
