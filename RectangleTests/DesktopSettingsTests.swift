import XCTest
@testable import Paneo

final class DesktopSettingsTests: XCTestCase {
    final class Memory: PreferenceBackend {
        var values: DesktopPreset = [:]
        var writes = 0
        var failAfter: Int?
        func get(_ key: DesktopOption) throws -> SavedSetting {
            if let value = values[key] { return value }
            return try SavedSetting(nil)
        }
        func set(_ key: DesktopOption, _ value: SavedSetting) throws {
            if failAfter == writes {
                failAfter = nil
                throw CocoaError(.fileWriteNoPermission)
            }
            values[key] = value
            writes += 1
        }
    }

    func testCrashDuringPreviewAndUserChange() throws {
        let memory = Memory()
        var journal = DesktopJournal()
        var disk = Data()
        let save: (DesktopJournal) throws -> Void = { disk = try JSONEncoder().encode($0) }
        try journal.preview([.hide: SavedSetting(true),.dockSize: SavedSetting(72)], backend:memory,save:save)
        try memory.set(.dockSize,SavedSetting(45))
        var fresh = try JSONDecoder().decode(DesktopJournal.self,from:disk)
        try fresh.revert(backend:memory,save:save)
        XCTAssertNil(try memory.get(.hide).decode())
        XCTAssertEqual(try memory.get(.dockSize).decode() as? Int,45)
    }

    func testPreviewFailureAndSuccessiveProfilesRestoreInitialValues() throws {
        let memory = Memory()
        var journal = DesktopJournal()
        memory.failAfter = 1
        XCTAssertThrowsError(try journal.preview([.hide: SavedSetting(false), .dockSize: SavedSetting(32)],backend:memory,save:{_ in}))
        XCTAssertNil(try memory.get(.hide).decode())
        XCTAssertNil(try memory.get(.dockSize).decode())
        for size in [48,60,90] {
            try journal.preview([.dockSize: SavedSetting(size)],backend:memory,save:{_ in})
            try journal.confirm(save:{_ in})
        }
        try journal.revert(all:true,backend:memory,save:{_ in})
        XCTAssertNil(try memory.get(.dockSize).decode())
    }

    func testInvalidInputCannotWritePreferences() throws {
        let memory = Memory()
        var journal = DesktopJournal()
        for bad in [try SavedSetting(-12),try SavedSetting(true),try SavedSetting("12")] {
            XCTAssertThrowsError(try journal.preview([.dockSize:bad],backend:memory,save:{_ in}))
        }
        XCTAssertEqual(memory.writes,0)
    }
}
