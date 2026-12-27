import XCTest
import AppKit
@testable import Paneo

final class ExtraActionGeometryTests: XCTestCase {
    func testPortraitFifthsCoverAnOffsetDisplayWithConsistentGaps() {
        let display = CGRect(x: -940, y: -320, width: 900, height: 1597)
        let rows = (0..<5).map { ExtraGeometry.slice(display, index: $0, count: 5, gap: 7) }
        XCTAssertEqual(rows.first?.minY, display.minY)
        XCTAssertEqual(rows.last?.maxY, display.maxY)
        for (first, next) in zip(rows, rows.dropFirst()) {
            XCTAssertEqual(first.maxY + 7, next.minY)
            XCTAssertEqual(first.width, display.width)
        }
    }

    func testFillUsesAvailableAreaWithoutCoveringNeighbours() {
        let screen = CGRect(x: -100, y: 30, width: 1200, height: 800)
        let right = CGRect(x: 710, y: 30, width: 390, height: 800)
        let lower = CGRect(x: -100, y: 540, width: 810, height: 290)
        let corner = ExtraGeometry.fill("fill-top-left", bounds: screen, blockers: [screen, right, lower], gap: 10)
        XCTAssertEqual(corner, CGRect(x: -100, y: 30, width: 800, height: 500))
        let side = ExtraGeometry.fill("fill-right", bounds: screen, blockers: [corner], gap: 10)
        XCTAssertEqual(side, right)
    }

    func testWinArrowFromRightToTopRightAndBackToOriginal() {
        let original = CGRect(x: 300, y: 140, width: 620, height: 470)
        let area = CGRect(x: 0, y: 28, width: 1440, height: 900)
        let corner = PaneArrowState.normal.pressing(.right).pressing(.up)
        XCTAssertEqual(corner.frame(in: area, normal: original, gap: 0),
                       CGRect(x: 720, y: 28, width: 720, height: 450))
        let back = corner.pressing(.down).pressing(.left)
        XCTAssertEqual(back.frame(in: area, normal: original, gap: 0), original)
    }

    func testStashLeavesOnlyRequestedStripAndKeepsTabsSeparate() {
        let screen = CGRect(x: 1512, y: -30, width: 1920, height: 1080)
        let window = CGRect(x: 1660, y: 190, width: 680, height: 420)
        for side in PaneSide.allCases {
            let frame = ExtraGeometry.stashed(window, at: side, screen: screen, sliver: 5)
            let strip = frame.intersection(screen)
            XCTAssertEqual(side.horizontal ? strip.width : strip.height, 5)
            XCTAssertEqual(frame.size, window.size)
            let tabs = (0..<8).map { ExtraGeometry.tab(at: side, screen: screen, index: $0, total: 8, width: 22) }
            XCTAssertTrue(tabs.allSatisfy { screen.contains($0) })
            for (one, two) in zip(tabs, tabs.dropFirst()) { XCTAssertFalse(one.intersects(two)) }
        }
    }

    func testAsymmetricTilingLeavesWideWindowAndTwoEqualRows() {
        let area = CGRect(x: 30, y: 40, width: 1608, height: 908)
        let cells = ExtraGeometry.tile("right-and-quarters", in: area, gap: 8)
        XCTAssertEqual(cells, [CGRect(x: 838, y: 40, width: 800, height: 908),
                               CGRect(x: 30, y: 40, width: 800, height: 450),
                               CGRect(x: 30, y: 498, width: 800, height: 450)])
    }
}

final class ExtraActionRecoveryTests: XCTestCase {
    private let displays = [CGRect(x: 0, y: 30, width: 1440, height: 900)]
    private let launch = Date(timeIntervalSinceReferenceDate: 750_000_000)
    private let parked = CGRect(x: -618, y: 80, width: 620, height: 470)
    private let home = CGRect(x: 300, y: 140, width: 620, height: 470)

    private final class Window: AccessibilityElement {
        var current: CGRect = .null
        var acceptsMove = false
        var moves = 0
        override var windowId: CGWindowID? { 25 }
        override var pid: pid_t? { 42 }
        override var frame: CGRect { current }

        override func setImmediateFrame(_ target: CGRect, from before: CGRect, sizeFirst: Bool,
                                        placement: ImmediateWindowPlacement? = nil) {
            moves += 1
            if acceptsMove { current = target }
        }
    }

    private func recovery(id: CGWindowID = 25) -> StashRecovery {
        StashRecovery(pid: 42, launchDate: launch, window: id, home: home, parked: parked, minimized: false)
    }

    func testDeniedAccessSurvivesASecondStashAndRelaunch() throws {
        let saved = recovery()
        func forbiddenLookup() -> StashRecovery.Lookup {
            XCTFail("Must not query AX while permission is revoked")
            return .gone
        }
        XCTAssertEqual(saved.restore(launch: launch, allowed: false, displays: displays,
                                     window: forbiddenLookup()), .retry)
        let active = [recovery(id: 26)]
        let merged = StashRecovery.remaining([saved], replacingWith: active) + active
        let data = try JSONEncoder().encode(merged)
        let relaunched = try JSONDecoder().decode([StashRecovery].self, from: data)
        XCTAssertEqual(relaunched, [saved, active[0]])
        XCTAssertEqual(StashRecovery.remaining(relaunched, replacingWith: [saved]), active)
    }

    func testRecoveryDoesNotTargetReusedPIDOrDifferentWindow() {
        let saved = recovery()
        XCTAssertEqual(saved.restore(launch: launch.addingTimeInterval(1), allowed: true,
                                     displays: displays, window: .unavailable), .stale)
        XCTAssertEqual(saved.restore(launch: launch, allowed: true, displays: displays, window: .gone), .stale)
        XCTAssertEqual(saved.restore(launch: launch, allowed: true, displays: displays, window: .unavailable), .retry)
        let window = Window(AXUIElementCreateSystemWide())
        window.current = parked
        XCTAssertEqual(recovery(id: 26).restore(launch: launch, allowed: true, displays: displays,
                                               window: .found(window)), .stale)
        XCTAssertEqual(window.moves, 0)
    }

    func testRejectedMoveRemainsPendingUntilWindowReturnsToScreen() {
        let saved = recovery()
        let window = Window(AXUIElementCreateSystemWide())
        window.current = parked
        XCTAssertEqual(saved.restore(launch: launch, allowed: true, displays: displays,
                                     window: .found(window)), .retry)
        XCTAssertEqual(window.current, parked)
        window.acceptsMove = true
        XCTAssertEqual(saved.restore(launch: launch, allowed: true, displays: displays,
                                     window: .found(window)), .restored)
        XCTAssertEqual(window.current, home)
        window.current = home.offsetBy(dx: 120, dy: 80)
        XCTAssertEqual(saved.restore(launch: launch, allowed: true, displays: displays,
                                     window: .found(window)), .restored)
        XCTAssertEqual(window.current, home.offsetBy(dx: 120, dy: 80))
        XCTAssertEqual(window.moves, 2)
    }
}
