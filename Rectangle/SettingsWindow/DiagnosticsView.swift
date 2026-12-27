import SwiftUI

struct DiagnosticsView: View {
    let enabled: Bool
    let conflict: Bool
    @ObservedObject private var wallpaper = WallpaperCoordinator.shared

    var body: some View {
        Form {
            Section(paneText("This Mac", "Этот Mac")) {
                LabeledContent("Paneo", value: Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")
                LabeledContent(paneText("macOS","macOS"), value: ProcessInfo.processInfo.operatingSystemVersionString)
                LabeledContent(paneText("Window controls", "Управление окнами"),
                               value: conflict ? paneText("Waiting for Rectangle", "Ожидание Rectangle") :
                                enabled ? paneText("Active", "Активно") : paneText("Needs access", "Нужен доступ"))
                Button(paneText("Open log…","Открыть журнал…")) { AppDelegate.instance.viewLogging(self) }
            }
            Section(PaneSection.wallpapers.name) {
                ForEach(wallpaper.displays) { display in
                    let target = wallpaper.library.targets.first { $0.displays.contains(display.id) }
                    let source = target.flatMap { wallpaper.current[$0.id] }
                    let item = wallpaper.library.items.first { $0.id == source }
                    LabeledContent {
                        VStack(alignment: .trailing) {
                            Text(item?.title ?? paneText("System background", "Системный фон"))
                            if let id = target?.id, let reason = wallpaper.reasons[id] {
                                Text(reason).foregroundStyle(.secondary)
                            }
                        }
                    } label: {
                        Text(display.name)
                        Text("\(Int(display.frame.width)) × \(Int(display.frame.height)) · \(display.scale, specifier: "%.1f")×")
                    }
                }
                if !wallpaper.error.isEmpty { Text(wallpaper.error).foregroundStyle(.red) }
            }
        }.formStyle(.grouped)
    }
}

#if DEBUG
extension AppDelegate {
    /// Explicit local smoke mode. No settings imports, input listeners, authorization prompts,
    /// persistent desktop assignments or changes to the underlying system wallpaper.
    @MainActor func startDesktopPreview() {
        let demo = WallpaperCoordinator.shared
        let args = ProcessInfo.processInfo.arguments
        let example = args.firstIndex(of: "--paneo-preview").flatMap {
            args.indices.contains($0+1) ? args[$0+1] : nil
        } ?? "Orbits"
        guard ["Orbits","Fireflies","Silk","Billiards"].contains(example) else { NSApp.terminate(self); return }
        demo.previewExample(onDesktop: WallpaperItem.examples.appendingPathComponent(example))
        openPreferences(self)
        DispatchQueue.main.async {
            Notification.Name.paneoSection.post(object: PaneSection.wallpapers)
        }
    }
}
#endif
