import AppKit
import MASShortcut
import XCTest
@testable import Paneo

final class PaneConfigTests: XCTestCase {
    private let commandKey = PaneCommand(id: "undo", title: "", symbol: "").key
    private let ids: Set<String> = ["undo", "redo", "save-layout"]
    private let space = "paneSystemNextSpace"

    func testLegacyRectangleJSONDoesNotRequirePaneoSection() throws {
        let data = Data(#"{"bundleId":"com.knollsoft.Rectangle","version":"1","shortcuts":{},"defaults":{}}"#.utf8)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file)
        let config = try XCTUnwrap(Defaults.readConfig(fileUrl: file))
        XCTAssertNil(config.paneo)
        try Data(repeating: 32, count: 1_048_577).write(to: file)
        XCTAssertNil(Defaults.readConfig(fileUrl: file))
    }

    func testTrustedRoundTripAndResetUseOnlyPaneoShortcutNamespace() throws {
        let suite = "PaneConfigTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let transformer = try XCTUnwrap(ValueTransformer(forName: NSValueTransformerName(rawValue: MASDictionaryTransformerName)))
        var value = PaneConfig()
        value.recoverOnDisconnect = true
        value.gestures.quick.enabled = true
        value.gestures.safeDistance = 48
        value.stash.iconSize = 26
        value.favorites = ["redo", "undo"]
        value.shortcuts[commandKey] = Shortcut(NSEvent.ModifierFlags.command.rawValue, 6)
        value.shortcuts[space] = Shortcut(NSEvent.ModifierFlags.control.rawValue, 124)
        let restored = try JSONDecoder().decode(PaneConfig.self, from: JSONEncoder().encode(value))
        XCTAssertTrue(restored.valid(extended: ids, builtIn: []))
        restored.write(active: true, transformer: transformer, defaults: defaults)
        let saved = PaneConfig.snapshot(defaults)
        XCTAssertEqual(saved.favorites, value.favorites)
        XCTAssertEqual(saved.gestures, value.gestures)
        XCTAssertEqual(saved.stash, value.stash)
        XCTAssertTrue(saved.recoverOnDisconnect)
        XCTAssertEqual(saved.shortcuts[commandKey]?.keyCode, 6)
        XCTAssertEqual(saved.shortcuts[space]?.keyCode, 124)
        PaneConfig.resetShortcuts(in: defaults)
        XCTAssertNil(defaults.object(forKey: commandKey))
        XCTAssertNil(defaults.object(forKey: space))
        XCTAssertEqual(defaults.stringArray(forKey: PaneConfig.favoritesKey), value.favorites)
    }

    func testPassiveImportDoesNotEnableActionSources() {
        var config = PaneConfig()
        config.recoverOnDisconnect = true
        config.gestures.trackpad.enabled = true
        config.gestures.panelEnabled = true
        config.gestures.radial.enabled = true
        config.gestures.targetsEnabled = true
        config.gestures.targets = [UUID()]
        config.shortcuts[space] = Shortcut(NSEvent.ModifierFlags.control.rawValue, 123)
        let safe = config.importing(active: false)
        XCTAssertFalse(safe.recoverOnDisconnect)
        XCTAssertFalse(safe.gestures.anyEnabled)
        XCTAssertFalse(safe.stash.enabled)
        XCTAssertTrue(safe.shortcuts.isEmpty)
        XCTAssertEqual(safe.gestures.targets, config.gestures.targets)
    }

    func testRejectsForeignKeysOutOfRangeValuesAndInvalidArrayLengths() {
        func rejected(_ edit: (inout PaneConfig) -> Void, line: UInt = #line) {
            var value = PaneConfig()
            edit(&value)
            XCTAssertFalse(value.valid(extended: ids, builtIn: []), line: line)
        }
        rejected { $0.version = 2 }
        rejected { $0.shortcuts["launchOnLogin"] = Shortcut(0, 7) }
        rejected { $0.shortcuts["paneCmd_zzzz"] = Shortcut(0, 7) }
        rejected { $0.shortcuts[commandKey] = Shortcut(0, 65000) }
        rejected { $0.gestures.safeDistance = 1e99 }
        rejected { $0.gestures.normalActions.removeLast() }
        rejected { $0.gestures.panelActions.removeAll() }
        rejected { $0.stash.hideDelay = -1 }
        rejected { $0.stash.iconSize = 500 }
        rejected { $0.favorites = ["custom:bad-uuid"] }
    }
}
