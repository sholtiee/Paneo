import AppKit
import XCTest
@testable import Paneo

final class GestureTests: XCTestCase {
    func testThrowUsesAXCoordinatesAndCanReturnThroughNeutralZone() throws {
        var options = GestureOptions()
        options.longEnabled = true
        options.longDistance = 150
        let customID = UUID()
        options.longActions[1] = .custom(customID)
        XCTAssertNil(options.selection(delta: CGPoint(x: 8, y: -3)))
        let near = try XCTUnwrap(options.selection(delta: CGPoint(x: 70, y: -70)))
        XCTAssertEqual(near.0, .upperRight)
        XCTAssertEqual(near.1, .window(.topRight))
        XCTAssertFalse(near.2)
        let far = try XCTUnwrap(options.selection(delta: CGPoint(x: 140, y: -140)))
        XCTAssertEqual(far.1, .custom(customID))
        XCTAssertTrue(far.2)
        XCTAssertEqual(options.selection(delta: CGPoint(x: -72, y: 80))?.1, .window(.bottomLeft))
        XCTAssertNil(options.selection(delta: .zero))
        options.normalActions[0] = .disabled
        XCTAssertNil(options.selection(delta: CGPoint(x: 55, y: 0)))
    }

    func testCustomGestureTracksRenamesButNotReusedNamesAfterDeletion() throws {
        var profile = WorkspaceProfile(kind: .custom, name: "Reading", entries: [WorkspaceEntry()])
        var archive = WorkspaceArchive()
        archive.save(profile)
        var options = GestureOptions()
        options.normalActions[0] = .custom(profile.id)
        options.targets = [profile.id]
        let restored = try JSONDecoder().decode(GestureOptions.self, from: JSONEncoder().encode(options))
        profile.name = "Review"
        archive.save(profile)
        XCTAssertEqual(restored.normalActions[0].customName(in: archive), "Review")
        XCTAssertEqual(restored.targets, [profile.id])
        archive.remove(profile.id)
        let replacement = WorkspaceProfile(kind: .custom, name: "Review", entries: [WorkspaceEntry()])
        archive.save(replacement)
        XCTAssertNil(restored.normalActions[0].customName(in: archive))
        XCTAssertFalse(restored.targets.contains(replacement.id))
    }

    func testMigratingNamesOnlyLinksExistingCustomPositions() throws {
        var options = GestureOptions()
        options.longEnabled = true
        let saved = try JSONEncoder().encode(options)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        old["targets"] = ["Read", "Layout only"]
        old["panelActions"] = [["custom": ["_0": "Read"]], ["custom": ["_0": "Missing"]]]
        var archive = WorkspaceArchive()
        let read = WorkspaceProfile(kind: .custom, name: "Read", entries: [WorkspaceEntry()])
        archive.save(read)
        archive.save(WorkspaceProfile(kind: .layout, name: "Layout only", entries: [WorkspaceEntry()]))
        let migrated = try GestureOptions.migrateNames(JSONSerialization.data(withJSONObject: old), in: archive)
        XCTAssertEqual(migrated.targets, [read.id])
        XCTAssertEqual(migrated.panelActions, [.custom(read.id), .disabled])
        XCTAssertTrue(migrated.longEnabled)
    }

    func testGesturesUseStableLayoutIDsAndRejectRenamedOrHiddenReplacements() {
        var archive = WorkspaceArchive()
        var layout = WorkspaceProfile(kind: .layout, name: "Writing", entries: [WorkspaceEntry()])
        let gesture = GestureAction.layout(layout.id)
        layout.name = "Drafting"
        archive.save(layout)
        XCTAssertEqual(gesture.layout(in: archive)?.name, "Drafting")
        layout.hideOthers = true
        archive.save(layout)
        XCTAssertNil(gesture.layout(in: archive))
        archive.remove(layout.id)
        archive.save(WorkspaceProfile(kind: .layout, name: "Drafting", entries: [WorkspaceEntry()]))
        XCTAssertNil(gesture.layout(in: archive))
    }

    func testExtendedGesturesRoundTripAndImportRequiresAnAllowedCommand() throws {
        var config = PaneConfig()
        config.favorites = []
        config.gestures.normalActions[0] = .command("nudge-right")
        config.gestures.longActions[0] = .layout(UUID())
        config.gestures.quickActions = [.command("stash-left"), .command("fill-top-right"),
                                        .command("tidy"), .command("third-fifth")]
        config.gestures.panelActions[0] = .layout(UUID())
        let restored = try JSONDecoder().decode(PaneConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(restored.gestures, config.gestures)
        XCTAssertTrue(restored.valid(extended: [], builtIn: []))
        XCTAssertFalse(restored.gestures.anyEnabled)
        for id in ["close", "quit-app", "hide-app", "last", "stash-all", "stash-all-but-front",
                   "toggle-stashed", "layout:Writing", "unknown"] {
            config.gestures.quickActions[0] = .command(id)
            XCTAssertFalse(config.valid(extended: [id], builtIn: []))
        }
    }

    @MainActor
    func testAssignableCommandsResolveToRealPaneCommands() {
        XCTAssertEqual(Set(GestureCommandGroup.catalog.keys), GestureCommandGroup.allowed)
        XCTAssertNil(GestureAction.command("quit-app").paneCommand)
        XCTAssertNil(GestureAction.command("stash-all").paneCommand)
    }

    func testQuickThrowUsesRecentMotionAndNeverChoosesLongOrDiagonal() {
        var options = GestureOptions()
        options.longEnabled = true
        var trail = GestureTrail()
        let older = CGPoint(x: 800, y: 200)
        let recent = CGPoint(x: 120, y: 80)
        let current = CGPoint(x: 200, y: 200)
        trail.record(older, time: 1.0)
        trail.record(recent, time: 1.18)
        XCTAssertEqual(trail.origin(at: 1.22, fallback: current), recent)
        XCTAssertEqual(trail.origin(at: 1.5, fallback: current), current)
        let quick = options.selection(delta: CGPoint(x: -300, y: -240), quick: true)
        XCTAssertEqual(quick?.0, .left)
        XCTAssertEqual(quick?.1, .window(.leftHalf))
        XCTAssertEqual(quick?.2, false)
    }

    func testTriggerMatchingDoesNotReserveAnUnmodifiedPrimaryClick() {
        var options = GestureOptions()
        XCTAssertFalse(options.anyEnabled)
        options.move = GestureTrigger([], button: 1)
        options.move.enabled = true
        XCTAssertNil(options.task(for: [], button: 1))
        options.move.button = 3
        XCTAssertEqual(options.task(for: .capsLock, button: 3), .move)
        XCTAssertNil(options.task(for: .shift, button: 3))
        options.resize = options.move
        XCTAssertTrue(options.hasConflict)
        XCTAssertNil(options.task(for: [], button: 3))
        XCTAssertNil(options.task(for: .option, button: 3))
        options.resize.modifiers = NSEvent.ModifierFlags.option.rawValue
        XCTAssertFalse(options.hasConflict)
        XCTAssertEqual(options.task(for: [.option, .capsLock], button: 3), .resize)
    }

    func testReservedMouseShortcutTakesPriorityWithoutErasingUserPreference() {
        var options = GestureOptions()
        options.move = GestureTrigger(.command, button: 5)
        options.move.enabled = true
        options.radial.enabled = true
        let filtered = options.excluding([options.move])
        XCTAssertNil(filtered.task(for: .command, button: 5))
        XCTAssertEqual(filtered.task(for: [.control, .command]), .radial)
        XCTAssertEqual(options.task(for: .command, button: 5), .move)
    }

    func testMouseCaptureContinuesUntilMatchingButtonUpEvenAfterKeyRelease() throws {
        var options = GestureOptions()
        options.move = GestureTrigger(.option, button: 1)
        options.move.enabled = true
        let filter = GestureInput(options)
        func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 1,
                                             windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        XCTAssertFalse(filter.filter(try event(.leftMouseDown)))
        XCTAssertFalse(filter.filter(try event(.leftMouseDragged, .option)))
        XCTAssertFalse(filter.filter(try event(.leftMouseUp)))
        XCTAssertTrue(filter.filter(try event(.leftMouseDown, .option)))
        XCTAssertTrue(filter.filter(try event(.leftMouseDragged)))
        XCTAssertTrue(filter.filter(try event(.leftMouseUp)))
        XCTAssertFalse(filter.filter(try event(.leftMouseUp)))
    }

    func testResizeKeepsFarCornerFixedAtMinimumAndHonorsDisplayEdges() {
        let visible = CGRect(x: -1200, y: -300, width: 1200, height: 900)
        let initial = CGRect(x: -1200, y: -300, width: 600, height: 500)
        let pointer = CGPoint(x: -1180, y: -295)
        var options = GestureOptions()
        let anchor = GestureResize(source: initial, minimum: CGSize(width: 350, height: 260), pointer: pointer,
                                   screen: visible, options: options)
        XCTAssertEqual(anchor.frame(delta: CGPoint(x: 720, y: 440)),
                       CGRect(x: -950, y: -60, width: 350, height: 260))
        options.keepPinnedEdges = true
        let pinned = GestureResize(source: initial, minimum: nil, pointer: pointer, screen: visible, options: options)
        XCTAssertEqual(pinned.frame(delta: CGPoint(x: 60, y: 30)),
                       CGRect(x: -1200, y: -300, width: 660, height: 530))
    }

    func testCenteredResizeDoesNotDrift() {
        var options = GestureOptions()
        options.centeredResize = true
        let display = CGRect(x: 0, y: 24, width: 1200, height: 900)
        let initial = display.insetBy(dx: 120, dy: 90)
        let anchor = GestureResize(source: initial, minimum: nil, pointer: initial.origin,
                                   screen: display, options: options)
        let resized = anchor.frame(delta: CGPoint(x: -44, y: 17))
        XCTAssertEqual(resized.size, CGSize(width: 1048, height: 686))
        XCTAssertEqual(resized.midX, display.midX)
        XCTAssertEqual(resized.midY, display.midY)
    }

    func testDropArbitrationPrefersExplicitTargetRegardlessOfMonitorOrder() {
        for first in [GestureDropArbiter.Observer.edges, .gestures] {
            var arbiter = GestureDropArbiter()
            let other: GestureDropArbiter.Observer = first == .edges ? .gestures : .edges
            // The first delivery clears the gesture session. The second must
            // still know an explicit drop already won, despite seeing no target.
            XCTAssertEqual(arbiter.claim(12, from: first, explicit: true), .explicit)
            XCTAssertNil(arbiter.claim(12, from: other, explicit: false))
            XCTAssertNil(arbiter.claim(12, from: .gestures, explicit: true))
            XCTAssertEqual(arbiter.claim(13, from: .edges, explicit: false), .edge)
            XCTAssertNil(arbiter.claim(12, from: .edges, explicit: false))
        }
    }

    func testUnmarkedReleaseCanOnlyBeCommittedByEdgeMonitor() {
        var arbiter = GestureDropArbiter()
        XCTAssertNil(arbiter.claim(21, from: .gestures, explicit: false))
        XCTAssertEqual(arbiter.claim(21, from: .edges, explicit: false), .edge)
        XCTAssertEqual(arbiter.claim(22, from: .edges, explicit: false), .edge)
        // The tap cannot reinterpret a quick release after the fallback committed.
        XCTAssertNil(arbiter.claim(22, from: .gestures, explicit: true))
        XCTAssertEqual(arbiter.claim(23, from: .gestures, explicit: true), .explicit)
    }

    func testAllPanelPositionsStayOnSecondaryDisplayWithReachableCells() {
        let display = CGRect(x: -1300, y: 255, width: 1200, height: 768)
        for placement in SnapPanelLocation.allCases {
            let frame = placement.frame(around: CGPoint(x: -1299, y: 1022), in: display, count: 6)
            XCTAssertTrue(display.contains(frame), placement.rawValue)
            let cells = SnapPanelLocation.cells(in: frame, count: 6)
            XCTAssertEqual(cells.count, 6)
            for cell in cells {
                XCTAssertTrue(frame.contains(cell))
                XCTAssertEqual(cells.filter { $0.contains(cell.centerPoint) }.count, 1)
            }
        }
    }

    func testTargetsWithSharedCenterRemainReachableAndModifiersCanBeInverted() throws {
        var options = GestureOptions()
        options.targetsEnabled = true
        options.targets = [UUID(), UUID()]
        XCTAssertFalse(options.acceptsDrag([]))
        XCTAssertTrue(options.acceptsDrag([.shift, .command]))
        options.invertDragModifiers = true
        XCTAssertFalse(options.acceptsDrag(.shift))
        XCTAssertTrue(options.acceptsDrag(.option))
        let visible = CGRect(x: 0, y: 0, width: 1280, height: 720)
        let first = try XCTUnwrap(GestureDrop.placeTarget(over: visible, visible: visible, excluding: []))
        let second = try XCTUnwrap(GestureDrop.placeTarget(over: visible.insetBy(dx: 70, dy: 40),
                                                           visible: visible, excluding: [first]))
        XCTAssertFalse(first.intersects(second))
        XCTAssertTrue(visible.contains(second))
    }
}
