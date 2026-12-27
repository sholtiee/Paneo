import XCTest
import AppKit
@testable import Paneo

/// Optional local check: uses Paneo-owned windows on the real desktop for a few seconds.
/// PANEO_TEST_MEDIA points to an isolated folder containing motion.mp4 and motion.gif.
@MainActor
final class DesktopPlaybackTests: XCTestCase {
    func testVisibleDesktopPlayback() async throws {
        guard let folder = ProcessInfo.processInfo.environment["PANEO_TEST_MEDIA"] else {
            // The default CI run only renders into private buffers, never onto the desktop.
            let samples = WallpaperCoordinator.shared.library.items.filter(\.example)
            XCTAssertEqual(Set(samples.map(\.path)), ["Orbits", "Silk", "Fireflies", "Billiards"])
            for sample in samples {
                let package = try ScenePackage(sample.url)
                let parameters = try JSONEncoder().encode(package.manifest.values([:]))
                let session = SceneSession(source: package.source, parameters: parameters)
                defer { session.stop() }
                let size = CGSize(width: 720, height: 480)
                let frame: Result<Data,Error> = await withCheckedContinuation { wait in
                    session.frame(time:0, size:size, cursor:nil) { wait.resume(returning:$0) }
                }
                let image = try WallpaperRaster(settings:sample.settings, size:size, scale:1).scene(frame.get())
                XCTAssertEqual(image.width,720)
            }
            return
        }
        let root = URL(fileURLWithPath: folder, isDirectory: true)
        let service = WallpaperCoordinator.shared
        let screens = NSScreen.screens
        let initial = screens.map { NSWorkspace.shared.desktopImageURL(for: $0) }
        XCTAssertFalse(screens.isEmpty)
        defer { service.stop() }
        for source in [WallpaperItem.examples.appendingPathComponent("Orbits"),
                       root.appendingPathComponent("motion.gif"), root.appendingPathComponent("motion.mp4")] {
            service.previewExample(onDesktop: source)
            func visibleFrame() -> CGImage? {
                guard let window = NSApp.windows.compactMap({$0 as? WallpaperWindow}).first(where: { $0.isVisible }),
                      window.ignoresMouseEvents, !window.canBecomeKey,
                      let content = window.surface.layer?.sublayers?.first?.contents,
                      CFGetTypeID(content as CFTypeRef) == CGImage.typeID else { return nil }
                return (content as! CGImage)
            }
            for _ in 0..<120 {
                if visibleFrame() != nil || !service.error.isEmpty { break }
                try await Task.sleep(nanoseconds: 80_000_000)
            }
            let a = try XCTUnwrap(visibleFrame(), "\(source.lastPathComponent) \(service.error)")
            // The test runner and XPC may be background-throttled. Require a *different*
            // visible frame, not just a callback within a fixed sleep interval.
            func waitForChange(from old: CGImage) async throws {
                for _ in 0..<40 {
                    if let image = visibleFrame(), image !== old { return }
                    if !service.error.isEmpty { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                XCTFail("\(source.lastPathComponent): no new visible frame in 2s; \(service.reasons) \(service.error)")
            }
            try await waitForChange(from:a)
            service.togglePause()
            try await Task.sleep(nanoseconds: 250_000_000)
            let frozen = try XCTUnwrap(visibleFrame())
            try await Task.sleep(nanoseconds: 300_000_000)
            XCTAssertTrue(visibleFrame() === frozen)
            service.togglePause()
            try await waitForChange(from:frozen)
            XCTAssertTrue(service.error.isEmpty, service.error)
            print("LIVE \(source.lastPathComponent): \(a.width)×\(a.height); playback, pause, resume")
            service.stop()
            XCTAssertFalse(NSApp.windows.contains(where: { $0 is WallpaperWindow && $0.isVisible }))
        }
        XCTAssertEqual(screens.map { NSWorkspace.shared.desktopImageURL(for:$0) }, initial)
    }
}
