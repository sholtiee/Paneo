import XCTest
@testable import Paneo

final class WorkspaceTests: XCTestCase {
    private let left = WorkspaceDisplay(id: "left", name: "Monitor", frame: CGRect(x: -1600, y: -300, width: 1600, height: 900))
    private let right = WorkspaceDisplay(id: "right", name: "Monitor", frame: CGRect(x: 0, y: 30, width: 1200, height: 800))

    func testFractionPercentageAndPointUnitsCanBeMixed() {
        let step = WorkspaceStep(anchor: .origin, x: "1pt", y: "0,25", width: "2/3", height: "50%")
        XCTAssertEqual(step.frame(current: .zero, in: right.frame), CGRect(x: 1, y: 230, width: 800, height: 400))
        XCTAssertFalse(WorkspaceStep(width: "1/0").valid)
        XCTAssertFalse(WorkspaceStep(height: "nan").valid)
        XCTAssertFalse(WorkspaceStep(height: "-5%").valid)
        XCTAssertTrue(WorkspaceStep(width: "", height: "").valid)
    }

    func testCapturedProportionsAdaptToReplacementMonitorWithoutLosingOffsets() {
        let original = CGRect(x: -1200, y: -210, width: 800, height: 450)
        let relative = WorkspaceStep.capture(frame: original, display: left, relative: true)
        let absolute = WorkspaceStep.capture(frame: original, display: left, relative: false)
        XCTAssertEqual(relative.frame(current: .zero, in: left.frame), original)
        XCTAssertEqual(absolute.frame(current: .zero, in: left.frame), original)
        XCTAssertEqual(relative.frame(current: .zero, in: right.frame), CGRect(x: 300, y: 110, width: 600, height: 400))
        XCTAssertEqual(absolute.frame(current: .zero, in: right.frame), CGRect(x: 400, y: 120, width: 800, height: 450))
    }

    func testDisplaySelectionAndOfflineFallbackUseIdentityNotDisplayName() {
        XCTAssertEqual(WorkspaceDisplay.destination("left", from: right, in: [left, right]), left)
        XCTAssertEqual(WorkspaceDisplay.destination("left", from: right, in: [right]), right)
        XCTAssertEqual(WorkspaceDisplay.destination("next", from: right, in: [left, right]), left)
        XCTAssertEqual(WorkspaceDisplay.destination("previous", from: left, in: [left, right]), right)
        XCTAssertEqual(WorkspaceDisplay.destination("#2", from: left, in: [left, right]), right)
        XCTAssertEqual(WorkspaceDisplay.destination("#7", from: left, in: [left, right]), left)
    }

    func testExactWindowIsNotTakenByLooseOrGlobalRule() {
        var profile = WorkspaceProfile(kind: .layout, name: "Writing", entries: [
            WorkspaceEntry(),
            WorkspaceEntry(bundle: "editor", title: "Day 2", rule: .loose),
            WorkspaceEntry(bundle: "editor", title: "Day 1", rule: .exact)
        ])
        let windows: [WorkspaceProfile.Window] = [
            .init(bundle: "editor", title: "Day 1"), .init(bundle: "editor", title: "Day 2 — edited"),
            .init(bundle: "browser", title: "Site"), .init(bundle: "reader", title: "Notes")
        ]
        XCTAssertEqual(profile.matches(windows), [0: 2, 1: 1, 2: 0])
        profile.allMatches = true
        XCTAssertEqual(profile.matches(windows), [0: 2, 1: 1, 2: 0, 3: 0])
    }

    func testRegexTitleFilteringHandlesUnicodeAndRejectsBrokenPattern() {
        var entry = WorkspaceEntry(bundle: "editor", title: #"^📝 Задачи \d+$"#, rule: .regex)
        let profile = WorkspaceProfile(kind: .layout, name: "Test", entries: [entry])
        XCTAssertEqual(profile.matches([.init(bundle: "editor", title: "📝 Задачи 24"),
                                        .init(bundle: "editor", title: "📝 Задачи xyz")]), [0: 0])
        entry.title = "foo("
        XCTAssertFalse(entry.valid)
    }

    func testAlternateFirstPositionRepeatedRestoreAndManualMoveReset() {
        let entry = WorkspaceEntry(steps: [WorkspaceStep(anchor: .left, width: "1/2", height: "1"),
                                           WorkspaceStep(kind: .restore)],
                                   alternates: [.init(source: right.id, displayName: right.name,
                                                      step: WorkspaceStep(anchor: .right, width: "1/3", height: "1"))])
        let start = CGRect(x: 25, y: 120, width: 580, height: 300)
        let first = WorkspaceCycle.plan(entry: entry, pid: 17, current: start, source: right, displays: [left, right], cycle: nil)
        XCTAssertEqual(first.target, CGRect(x: 800, y: 30, width: 400, height: 800))
        let restore = WorkspaceCycle.plan(entry: entry, pid: 17, current: first.target, source: right,
                                           displays: [left, right], cycle: first.cycle)
        XCTAssertEqual(restore.target, start)
        let moved = CGRect(x: 100, y: 120, width: 680, height: 300)
        let reset = WorkspaceCycle.plan(entry: entry, pid: 17, current: moved, source: right,
                                         displays: [left, right], cycle: first.cycle)
        XCTAssertEqual(reset.target, first.target)
        XCTAssertEqual(reset.cycle.original, moved)
    }

    func testVersionedRoundTripRejectsUnusableEntriesAndNewerSchema() throws {
        let item = WorkspaceProfile(kind: .layout, name: "Working", entries: [WorkspaceEntry()])
        var archive = WorkspaceArchive(profiles: [item])
        XCTAssertEqual(try WorkspaceArchive.decode(archive.encoded()), archive)
        archive.profiles[0].entries[0].steps = []
        XCTAssertThrowsError(try WorkspaceArchive.decode(archive.encoded()))
        XCTAssertThrowsError(try WorkspaceArchive.decode(Data(#"{"version":2}"#.utf8))) { error in
            guard case WorkspaceArchive.Failure.unsupported = error else { return XCTFail("Unknown schema must be rejected") }
        }
    }

    func testCloudMergeCombinesIndependentEditsAndHonorsDeletion() {
        let a = WorkspaceProfile(kind: .layout, name: "A", entries: [WorkspaceEntry()])
        let b = WorkspaceProfile(kind: .custom, name: "B", entries: [WorkspaceEntry()])
        var local = WorkspaceArchive(profiles: [a, b])
        var remote = local
        local.remove(a.id)
        remote.profiles[1].name = "Edited on another Mac"
        remote.profiles[1].modified = b.modified.addingTimeInterval(10)
        let merged = local.merged(with: remote)
        XCTAssertEqual(merged.profiles.map(\.name), ["Edited on another Mac"])
        XCTAssertEqual(merged, remote.merged(with: local))
        XCTAssertEqual(merged, merged.merged(with: remote))
    }

    func testAutomationNeverTravelsAndOnlyUnchangedProfilesKeepLocalConsent() throws {
        var item = WorkspaceProfile(kind: .layout, name: "Work", entries: [WorkspaceEntry(bundle: "editor")])
        item.trigger = .newWindow
        item.launch = true
        item.raise = true
        item.hideOthers = true
        let local = WorkspaceArchive(profiles: [item])
        let exported = try WorkspaceArchive.decode(local.portable.encoded())
        XCTAssertEqual(exported.profiles[0].trigger, .manual)
        XCTAssertFalse(exported.profiles[0].launch || exported.profiles[0].raise || exported.profiles[0].hideOthers)
        XCTAssertEqual(local.mergingSynced(exported), local, "An unchanged sync echo retains this Mac's opt-ins")
        XCTAssertEqual(WorkspaceArchive().mergingSynced(local), exported, "A foreign file cannot grant permissions")
        var changed = local
        changed.profiles[0].entries[0].bundle = "other"
        changed.profiles[0].modified = item.modified.addingTimeInterval(10)
        XCTAssertEqual(local.mergingSynced(changed), changed.portable)
        changed.profiles[0].modified = item.modified
        let tied = local.mergingSynced(changed)
        XCTAssertEqual(tied, tied.portable, "An edited profile reusing its timestamp must also lose consent")
    }
}
