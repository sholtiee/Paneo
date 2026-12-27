import XCTest
@testable import Paneo

final class AppearanceProfileTests: XCTestCase {
    func testBuiltinsHaveDistinctPersistentShortcutsAndRequireAutomaticConsent() {
        let templates = AppearanceProfile.Template.allCases
        let profiles = templates.map { $0.makeProfile() }
        XCTAssertEqual(profiles.count, 4)
        XCTAssertEqual(Set(profiles.map(\.shortcutKey)).count, 4)
        XCTAssertEqual(templates.map { $0.makeProfile().id }, profiles.map(\.id))
        XCTAssertTrue(profiles.allSatisfy(\.valid))
        XCTAssertTrue(profiles.allSatisfy { $0.systemValues(automatic: true).isEmpty })
        var work = AppearanceProfile.Template.work.makeProfile()
        XCTAssertFalse(work.systemValues(automatic: false).isEmpty)
        work.allowAutomaticSystem = true
        XCTAssertEqual(work.systemValues(automatic: true), work.systemValues(automatic: false))
        work.includeSystem = false
        XCTAssertTrue(work.systemValues(automatic: true).isEmpty)
    }

    func testScheduleDoesNotFireOnStartupImportOrRepeatedMinute() throws {
        var clock = ProfileSchedule()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let start = Date(timeIntervalSince1970: 3600)
        var profile = AppearanceProfile(name: "Morning", dailyMinute: 60)
        XCTAssertNil(clock.due(at: start, profiles: [profile], calendar: calendar))
        XCTAssertNil(clock.due(at: start.addingTimeInterval(30), profiles: [profile], calendar: calendar))
        profile.dailyMinute = 61
        XCTAssertEqual(clock.due(at: start.addingTimeInterval(60), profiles: [profile], calendar: calendar)?.id, profile.id)
        XCTAssertNil(clock.due(at: start.addingTimeInterval(70), profiles: [profile], calendar: calendar))
        XCTAssertNil(clock.due(at: start, profiles: [profile], calendar: calendar))
        XCTAssertNil(clock.due(at: start.addingTimeInterval(60), profiles: [profile], calendar: calendar))
        XCTAssertEqual(clock.due(at: start.addingTimeInterval(86460), profiles: [profile], calendar: calendar)?.id, profile.id)
    }

    func testDisplayTriggerPrefersSpecificIDAndIgnoresUnchangedConfiguration() {
        let all = AppearanceProfile(name: "Any", connectedDisplay: "*")
        let studio = AppearanceProfile(name: "Studio", connectedDisplay: "stable-id")
        XCTAssertNil(ProfileSchedule.connected([], profiles: [all, studio]))
        XCTAssertEqual(ProfileSchedule.connected(["stable-id"], profiles: [all, studio]), studio)
        XCTAssertEqual(ProfileSchedule.connected(["other"], profiles: [all, studio]), all)
    }

    func testImportResetsTriggersConsentAndHotkeysAndUsesOnlyLocalMedia() throws {
        let local = WallpaperItem(kind: .scene, path: "Orbits", example: true, name: "Orbits")
        var remote = local
        remote.id = UUID()
        let unused = WallpaperItem(kind: .video, path: "/tmp/private.mov", name: "Unrelated")
        let library = WallpaperLibrary(items: [remote, unused],
                                       targets: [WallpaperTarget(displays: ["left"], playlist: [remote.id])])
        var original = AppearanceProfile.Template.work.makeProfile()
        original.captured = try AppearanceProfile.snapshot(library)
        original.wallpaper = .snapshot
        original.allowAutomaticSystem = true
        original.layoutID = UUID()
        original.connectedDisplay = "*"
        original.dailyMinute = 580
        let file = try original.exported()
        XCTAssertThrowsError(try AppearanceProfile.imported(file, local: WallpaperLibrary()))
        let imported = try AppearanceProfile.imported(file, local: WallpaperLibrary(items: [local]))
        XCTAssertFalse(imported.automated)
        XCTAssertFalse(imported.allowAutomaticSystem)
        XCTAssertFalse(imported.includeSystem)
        XCTAssertNil(imported.layoutID)
        XCTAssertNotEqual(imported.shortcutKey, original.shortcutKey)
        let captured = try WallpaperLibrary.decode(XCTUnwrap(imported.captured))
        XCTAssertEqual(captured.items.map(\.id), [local.id])
        XCTAssertEqual(captured.targets.first?.playlist, [local.id])
    }
}
