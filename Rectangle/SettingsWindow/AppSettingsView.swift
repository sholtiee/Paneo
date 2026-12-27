/// AppSettingsView.swift

import AppKit
import SwiftUI

class AppSettingsViewController: NSViewController {
    private var hostingController: NSHostingController<AppSettingsView>!

    override func viewDidLoad() {
        super.viewDidLoad()

        let swiftUIView = AppSettingsView()
        hostingController = NSHostingController(rootView: swiftUIView)

        addChild(hostingController)
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hostingController.view)

        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }
}

struct AppSettingsView: View {
    @State private var viewModel = AppSettingsViewModel()

    var body: some View {
        Form {
            LanguageSettings()

            // MARK: - App & Updates
            Section {
                Toggle("Launch on login", isOn: $viewModel.launchOnLogin)
                Toggle("Hide menu bar icon", isOn: $viewModel.hideMenuBarIcon)

                if viewModel.hideMenuBarIcon {
                    Text("When the menu bar icon is hidden, relaunch Paneo from Finder to open")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section {
                if AppDelegate.instance.updaterController != nil {
                HStack {
                    Button(viewModel.hasPendingUpdate ? String(localized: "Update Available…") : String(localized: "Check for Updates…")) {
                        viewModel.checkForUpdates()
                    }
                    Spacer()
                    Text(viewModel.versionString)
                        .foregroundColor(.secondary)
                        .font(.callout)
                }
                Toggle("Check for updates automatically", isOn: $viewModel.checkForUpdatesAutomatically)
                } else { LabeledContent("Paneo", value: viewModel.versionString) }
            }

            Section {
                Toggle("Remove keyboard shortcut restrictions", isOn: $viewModel.allowAnyShortcut)
            }

            // MARK: - Footer Actions
            Section {
                HStack {
                    Button {
                        viewModel.importConfig()
                    } label: {
                        Label("Import", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        viewModel.exportConfig()
                    } label: {
                        Label("Export", systemImage: "square.and.arrow.up")
                    }
                }

                Button("Restore Default Shortcuts & Snap Areas") {
                    viewModel.restoreDefaults()
                }

            }
        }
        .formStyle(.grouped)
        .frame(maxWidth: .infinity)
    }
}

private struct LanguageSettings: View {
    @State private var language = PaneoLanguage.selected
    @State private var restarting = false
    @State private var restartFailed = false

    var body: some View {
        Section {
            Picker(paneText("Language", "Язык"), selection: $language) {
                ForEach(PaneoLanguage.allCases, id: \.self) { option in
                    Text(option.title).tag(option)
                }
            }
            .accessibilityIdentifier("paneoLanguage")
            .disabled(restarting)
            .onChange(of: language) { _, choice in
                choice.persist(in: .standard)
                restartFailed = false
            }
            if language != PaneoLanguage.atLaunch {
                HStack {
                    Text(restartFailed
                         ? paneText("Quit and reopen Paneo to change the language.", "Закройте и снова откройте Paneo, чтобы сменить язык.")
                         : paneText("The language will change when Paneo restarts.", "Язык изменится после перезапуска Paneo."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(paneText("Restart Paneo", "Перезапустить Paneo"), action: restart)
                        .disabled(restarting)
                }
            }
        }
    }

    private func restart() {
        restarting = true
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { app, _ in
            DispatchQueue.main.async {
                guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                    restarting = false
                    restartFailed = true
                    return
                }
                NSApp.terminate(nil)
            }
        }
    }
}
