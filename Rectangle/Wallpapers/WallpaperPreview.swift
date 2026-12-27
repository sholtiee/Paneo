import SwiftUI

struct WallpaperPoster: View {
    let item: WallpaperItem
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: item.kind == .scene ? "sparkles" : "film").foregroundStyle(.secondary)
            }
        }
        .frame(width: 56, height: 36)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .accessibilityHidden(true)
        .task(id: item.id) { image = await WallpaperFiles.poster(item) }
    }
}

struct WallpaperPreview: NSViewRepresentable {
    let item: WallpaperItem
    let revision: Int
    let paused: Bool
    let update: (String) -> Void

    @MainActor
    final class Coordinator {
        weak var surface: WallpaperSurface?
        var active: WallpaperPlayer?
        var pending: WallpaperPlayer?
        var task: Task<Void, Never>?
        var last: WallpaperItem?
        var revision = 0
        var paused = false
        var visible = true
        var observer: NSObjectProtocol?

        func observe(_ view: WallpaperSurface) {
            surface = view
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                              object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let window = self.surface?.window, notification.object as? NSWindow === window else { return }
                    self.visible = window.occlusionState.contains(.visible)
                    self.active?.setPaused(self.paused || !self.visible, muted: true)
                }
            }
        }

        func configure(_ preview: WallpaperPreview) {
            paused = preview.paused
            active?.setPaused(paused || !visible, muted: true)
            guard last != preview.item || revision != preview.revision else { return }
            if last?.id != preview.item.id {
                active?.stop()
                active = nil
                surface?.reset()
            }
            last = preview.item
            revision = preview.revision
            pending?.stop()
            task?.cancel()
            task = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled, let self else { return }
                let player = WallpaperPlayer(item: preview.item, size: CGSize(width: 800, height: 450), scale: 1)
                self.pending = player
                player.cursor = { [weak self] in
                    guard let view = self?.surface, let window = view.window else { return nil }
                    let local = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                    guard view.bounds.contains(local) else { return nil }
                    return CGPoint(x: 800 * local.x / view.bounds.width, y: 450 * (1 - local.y / view.bounds.height))
                }
                player.onFrame = { [weak self, weak player] image in
                    guard let self, let player else { return }
                    if self.pending === player {
                        self.active?.stop()
                        self.active = player
                        self.pending = nil
                        player.setPaused(self.paused || !self.visible, muted: true)
                        preview.update("")
                    }
                    guard self.active === player else { return }
                    self.surface?.show(image, settings: preview.item.settings)
                }
                player.onError = { [weak self] error in
                    self?.pending = nil
                    preview.update(error.localizedDescription)
                }
                player.setPaused(true, muted: true)
                player.start()
            }
        }

        func stop() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            task?.cancel()
            active?.stop()
            pending?.stop()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WallpaperSurface {
        let surface = WallpaperSurface(frame: .zero)
        context.coordinator.observe(surface)
        return surface
    }
    func updateNSView(_ nsView: WallpaperSurface, context: Context) { context.coordinator.configure(self) }
    static func dismantleNSView(_ nsView: WallpaperSurface, coordinator: Coordinator) { coordinator.stop() }
}
