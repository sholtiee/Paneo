import XCTest
@testable import Paneo

final class WallpaperEditingTests: XCTestCase {
    private func editable() throws -> WallpaperItem {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let template = try ScenePackage(WallpaperItem.resources.appendingPathComponent("Template"))
        let root = try template.duplicate(in: folder, name: "Editable")
        return try WallpaperItem.load(root)
    }

    func testRecoveryDoesNotOverwriteUntilRequestedAndKeepsBrokenDraft() async throws {
        let item = try editable()
        let history = SceneHistory(folder: item.url.deletingLastPathComponent().appendingPathComponent("History"))
        let package = try ScenePackage(item.url)
        try await history.record(package, for: item.id)
        let script = item.url.appendingPathComponent("scene.js")
        let broken = Data("function frame({".utf8)
        try broken.write(to: script, options: .atomic)
        XCTAssertEqual(try Data(contentsOf: script), broken)
        let backup = try await history.restore(item)
        XCTAssertEqual(try Data(contentsOf: backup.appendingPathComponent("scene.js")), broken)
        XCTAssertEqual(try ScenePackage(item.url).source, package.source)

        try Data((package.source + "\n// new").utf8).write(to: script, options: .atomic)
        try await history.record(ScenePackage(item.url), for: item.id)
        _ = try await history.restore(item)
        XCTAssertEqual(try ScenePackage(item.url).source, package.source)
    }

    @MainActor
    func testWatcherRearmsAfterAtomicEditorSavesAndStopsOnDeselection() async throws {
        let item = try editable()
        let script = item.url.appendingPathComponent("scene.js")
        let watcher = SceneWatcher()
        defer { watcher.stop() }
        for index in 1...2 {
            let notification = expectation(description: "edit \(index)")
            watcher.watch(item.url) { notification.fulfill() }
            try Data("function frame(){/* \(index) */}".utf8).write(to: script, options: .atomic)
            await fulfillment(of: [notification], timeout: 3)
        }
        let unexpected = expectation(description: "deselected")
        unexpected.isInverted = true
        watcher.watch(nil) { unexpected.fulfill() }
        try Data("function frame(){}".utf8).write(to: script, options: .atomic)
        await fulfillment(of: [unexpected], timeout: 0.6)
    }
}
