import AppKit
import CoreImage

/// One in-flight frame per player. Pauses stop the timer and freeze simulated time.
@MainActor
final class WallpaperPlayer {
    let item: WallpaperItem
    let raster: WallpaperRaster
    var onFrame: ((CGImage) -> Void)?
    var onError: ((Error) -> Void)?
    var cursor: (() -> CGPoint?)?
    private(set) var hasFrame = false
    private(set) var finished = false
    private(set) var elapsed = 0.0
    private var lastTick = 0.0
    private var paused = false
    private var muted = false
    private var stopped = false
    private var pending = false
    private var gif: WallpaperGIF?
    private var gifIndex = -1
    private var movie: WallpaperMovie?
    private var scene: SceneSession?
    private var revision: ScenePackage?
    private var load: Task<Void, Never>?
    private var timer: Timer?
    private var watchdog: DispatchWorkItem?
    private let queue = DispatchQueue(label: "Paneo.wallpaper.frames", qos: .userInitiated)

    init(item: WallpaperItem, size: CGSize, scale: CGFloat) {
        self.item = item
        raster = WallpaperRaster(settings: item.settings, size: size, scale: scale)
    }

    func start() {
        let timeout = DispatchWorkItem { [weak self] in self?.fail(WallpaperError.timedOut) }
        watchdog = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: timeout)
        load = Task { [weak self, item] in
            do {
                guard item.settings.valid else { throw WallpaperError.invalidSettings }
                switch item.kind {
                case .video:
                    let movie = try await WallpaperMovie(url: item.url, settings: item.settings)
                    try Task.checkCancellation()
                    self?.movie = movie
                case .gif:
                    let gif = try await Task.detached(priority: .userInitiated) {
                        try WallpaperGIF(url: item.url, settings: item.settings)
                    }.value
                    try Task.checkCancellation()
                    self?.gif = gif
                case .scene:
                    let package = try await Task.detached(priority: .userInitiated) { try ScenePackage(item.url) }.value
                    try Task.checkCancellation()
                    let parameters = try JSONEncoder().encode(package.manifest.values(item.settings.parameters))
                    if !item.example { self?.revision = package }
                    self?.scene = SceneSession(source: package.source, parameters: parameters)
                }
                self?.updateClock()
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    func setPaused(_ value: Bool, muted: Bool) {
        guard paused != value || self.muted != muted else { return }
        paused = value
        self.muted = muted
        updateClock()
    }

    func stop() {
        stopped = true
        load?.cancel()
        watchdog?.cancel()
        timer?.invalidate()
        timer = nil
        movie?.setPlaying(false, volume: 0)
        movie = nil
        gif = nil
        scene?.stop()
        scene = nil
        cursor = nil
        onFrame = nil
        onError = nil
    }

    private func updateClock() {
        guard !stopped, gif != nil || movie != nil || scene != nil else { return }
        let shouldRun = !finished && (!paused || !hasFrame)
        movie?.setPlaying(shouldRun, volume: muted || !hasFrame || paused ? 0 : item.settings.volume)
        if !shouldRun {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let fps = item.settings.fps == 0 ? (movie?.fps ?? 60) : item.settings.fps
            let timer = Timer(timeInterval: 1.0 / Double(max(1, fps)), repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            self.timer = timer
            lastTick = ProcessInfo.processInfo.systemUptime
            RunLoop.main.add(timer, forMode: .common)
            tick()
        }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if hasFrame { elapsed += max(0, now - lastTick) }
        lastTick = now
        guard !pending, !stopped else { return }
        let time = elapsed * item.settings.speed
        if let gif {
            let index = gif.index(at: gif.clip.position(time, looping: item.settings.loop))
            if !item.settings.loop && time >= gif.clip.end - gif.clip.start {
                finished = true
                updateClock()
            }
            guard index != gifIndex else { return }
            gifIndex = index
            render { [raster] in try gif.frame(at: index, raster: raster) }
        } else if let movie {
            do {
                if let image = try movie.frame() { render { [raster] in try raster.render(image) } }
                if movie.finished { finished = true; updateClock() }
            } catch { fail(error) }
        } else if let scene {
            pending = true
            scene.frame(time: time, size: raster.size, cursor: item.settings.cursor ? cursor?() : nil) { [weak self] result in
                guard let self, !self.stopped else { return }
                switch result {
                case .failure(let error): self.fail(error)
                case .success(let data): self.render { [raster = self.raster] in try raster.scene(data) }
                }
            }
        }
    }

    private func render(_ draw: @escaping () throws -> CGImage) {
        pending = true
        queue.async { [weak self] in
            let result = autoreleasepool { Result(catching: draw) }
            DispatchQueue.main.async {
                guard let self, !self.stopped else { return }
                self.pending = false
                switch result {
                case .success(let frame):
                    let first = !self.hasFrame
                    self.hasFrame = true
                    if let package = self.revision {
                        self.revision = nil
                        Task { [id = self.item.id] in try? await SceneHistory.shared.record(package, for: id) }
                    }
                    self.watchdog?.cancel()
                    self.onFrame?(frame)
                    if first { self.updateClock() }
                case .failure(let error): self.fail(error)
                }
            }
        }
    }

    private func fail(_ error: Error) {
        guard !stopped else { return }
        let callback = onError
        stop()
        callback?(error)
    }
}
