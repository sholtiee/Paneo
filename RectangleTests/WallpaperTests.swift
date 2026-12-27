import XCTest
import SwiftUI
import UniformTypeIdentifiers
@testable import Paneo

final class WallpaperTests: XCTestCase {
    private func tempFolder() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testAssignmentRetainsOtherDisplaysAndStablePlaylistAfterProfileRoundTrip() throws {
        let first = WallpaperItem(kind: .gif, path: "/tmp/first.gif", name: "First")
        let second = WallpaperItem(kind: .video, path: "/tmp/second.mov", name: "Second")
        var state = WallpaperLibrary(items: [first, second])
        let mirror = WallpaperTarget(displays: ["left", "right"], mode: .mirror, playlist: [first.id, second.id])
        state.assign(mirror)
        state.assign(WallpaperTarget(displays: ["left"], playlist: [second.id]))
        let restored = try WallpaperLibrary.decode(JSONEncoder().encode(state))
        XCTAssertEqual(restored.targets.map(\.displays), [["right"], ["left"]])
        XCTAssertEqual(restored.targets[0].next(after: first.id), second.id)
        XCTAssertEqual(restored.targets[0].next(after: second.id), first.id)
        state.targets[0].playlist.append(UUID())
        XCTAssertThrowsError(try WallpaperLibrary.decode(JSONEncoder().encode(state)))
    }

    func testTrimmedLoopUsesSourceTimeAndRejectsOutOfRangeStart() throws {
        var settings = WallpaperSettings()
        settings.start = 2
        settings.end = 6
        let clip = try WallpaperClip(settings: settings, duration: 10)
        XCTAssertEqual(clip.position(4.5, looping: true), 2.5)
        XCTAssertEqual(clip.position(4.5, looping: false), 6)
        XCTAssertThrowsError(try WallpaperClip(settings: settings, duration: 1))
    }

    func testRealDeflatedPackageImportsAndInvalidEditsKeepDefaults() throws {
        let folder = try tempFolder()
        let url = folder.appendingPathComponent("test.paneowallpaper")
        // A flat three-file ZIP: numeric gravity, minimal scene and a 1px PNG.
        let zip = try XCTUnwrap(Data(base64Encoded: "UEsDBBQAAAAIAK+Qm13KQ1vAkwAAAN8AAAANAAAAbWFuaWZlc3QuanNvbkWOwQrCMBBEf0VyllJv4g/4A+JFPGzbsUaSNCTbain9d3dLxNvM22FmF5PbJzxdkbIdgjntDvudsZ0I44aWXMXIbIQF8lB6KR6B06wgtwioXllhTJgs3oqLrGLotwslKWCZkeNtKRN9osnyrAGe49YfRt8gKXHUwCk6/1Pe/n709FFV16IzIxbc4UGjY3HH9b5+AVBLAwQUAAAACACvkJtdQ6fndicAAAAoAAAACAAAAHNjZW5lLmpzSyvNSy7JzM9TSCtKzE3V0KxOSkzOTi/KL81L0VBXNjQAQXVN61oAUEsDBBQAAAAIAK+Qm10a394tPwAAAEYAAAALAAAAcHJldmlldy5wbmfrDPBz5+WS4mJgYOD19HAJAtKMIMzBBiTlRY90giVcHEMq5iQnJCT84GdgZGFkkCue4wCUYPB09XNZ55TQBABQSwECFAMUAAAACACvkJtdykNbwJMAAADfAAAADQAAAAAAAAAAAAAAgAEAAAAAbWFuaWZlc3QuanNvblBLAQIUAxQAAAAIAK+Qm11Dp+d2JwAAACgAAAAIAAAAAAAAAAAAAACAAb4AAABzY2VuZS5qc1BLAQIUAxQAAAAIAK+Qm10a394tPwAAAEYAAAALAAAAAAAAAAAAAACAAQsBAABwcmV2aWV3LnBuZ1BLBQYAAAAAAwADAKoAAABzAQAAAAA="))
        try zip.write(to: url)
        let files = try SceneArchive(url: url).contents()
        let root = try ScenePackage.create(files: files, named: "Test", in: folder)
        let scene = try ScenePackage(root)
        XCTAssertEqual(scene.manifest.values(["gravity": .number(15)]), ["gravity": .number(15)])
        XCTAssertEqual(scene.manifest.values(["gravity": .number(-1), "stale": .boolean(true)]), ["gravity": .number(8)])
        var tampered = zip
        tampered[50] ^= 0x80
        try tampered.write(to: url)
        XCTAssertThrowsError(try SceneArchive(url: url).contents())
        let source = root.appendingPathComponent("scene.js")
        try FileManager.default.removeItem(at: source)
        try FileManager.default.createSymbolicLink(at: source, withDestinationURL: url)
        XCTAssertThrowsError(try ScenePackage(root))
    }

    func testBoundedSceneRenderingRejectsMalformedCommandsAndRespectsScale() throws {
        let raster = WallpaperRaster(settings: WallpaperSettings(), size: CGSize(width: 48, height: 24), scale: 2)
        let frame = ##"{"background":"#010203","commands":[["circle",12,12,8,"#FF0000",1],["line",0,0,10,10,2,"#FFFFFF",0.5],["rect",2,3,4,5,"#222222",1]]}"##
        let image = try raster.scene(Data(frame.utf8))
        XCTAssertEqual(image.width, 96)
        XCTAssertEqual(image.height, 48)
        XCTAssertThrowsError(try raster.scene(Data(frame.replacingOccurrences(of: "circle", with: "invalid").utf8)))
        XCTAssertThrowsError(try raster.scene(Data(frame.replacingOccurrences(of: "0.5", with: "2").utf8)))
    }

    func testGIFUsesIndividualDelaysAndReturnsCorrectFrameAcrossLoop() throws {
        let url = try tempFolder().appendingPathComponent("delays.gif")
        let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 2, nil))
        let raster = WallpaperRaster(settings: WallpaperSettings(), size: CGSize(width: 16, height: 16), scale: 1)
        for (color, delay) in [("#123456", 0.1), ("#FFFFFF", 0.4)] {
            let frame = try raster.scene(Data(#"{"background":"\#(color)","commands":[]}"#.utf8))
            let options = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
            CGImageDestinationAddImage(writer, frame, options)
        }
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let gif = try WallpaperGIF(url: url, settings: WallpaperSettings())
        XCTAssertEqual(gif.index(at: 0.05), 0)
        XCTAssertEqual(gif.index(at: 0.11), 1)
        XCTAssertEqual(gif.index(at: gif.clip.position(0.52, looping: true)), 0)
        XCTAssertEqual(try gif.frame(at: 1, raster: raster).width, 16)
    }

    func testLockPausesEvenWithoutEnergyOrFullscreenPolicy() {
        let policy = WallpaperPolicy(pauseFullscreen: false, pauseBattery: false, pauseLowPower: false)
        let environment = WallpaperEnvironment(sleeping: true)
        XCTAssertNotNil(environment.pauseReason(policy, displays: []))
    }

    @MainActor
    func testDesktopWindowIsNonactivatingAndBelowFinderIcons() throws {
        let display = try XCTUnwrap(WallpaperDisplay.connected().first)
        let window = WallpaperWindow(display: display)
        defer { window.close() }
        XCTAssertFalse(window.canBecomeMain)
        XCTAssertFalse(window.canBecomeKey)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertGreaterThan(window.level.rawValue, Int(CGWindowLevelForKey(.desktopWindow)))
        XCTAssertLessThan(window.level.rawValue, Int(CGWindowLevelForKey(.desktopIconWindow)))
        XCTAssertEqual(window.frame, display.frame)
    }
}
