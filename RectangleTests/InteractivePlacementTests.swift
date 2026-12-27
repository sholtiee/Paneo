import XCTest
@testable import Paneo

final class InteractivePlacementTests: XCTestCase {
    private let placement = InteractivePlacement(
        display: WorkspaceDisplay(id: "other", name: "Monitor", frame: CGRect(x: -1600, y: -300, width: 1600, height: 900)),
        size: CGSize(width: 160, height: 120))
    private let centered = WorkspaceStep(width: "800pt", height: "1/2", destination: "next")

    func testMovingToEdgeKeepsSizeAndRelativeDisplayChoice() {
        let moved = placement.adjusting(centered, translation: CGSize(width: -100, height: 200))
        XCTAssertEqual(moved.id, centered.id)
        XCTAssertEqual(moved.destination, "next")
        XCTAssertEqual(moved.displayName, "")
        XCTAssertEqual(moved.anchor, .origin)
        XCTAssertEqual([moved.x, moved.y, moved.width, moved.height], ["0%", "50%", "50%", "50%"])
        XCTAssertEqual(moved.frame(current: .zero, in: CGRect(x: 0, y: 0, width: 1000, height: 700)),
                       CGRect(x: 0, y: 350, width: 500, height: 350))
    }

    func testCornerDragPinsOppositeCornerAndCannotInvertWindow() {
        let expanded = placement.adjusting(centered, translation: CGSize(width: -200, height: 200), grip: .bottomLeft)
        XCTAssertEqual(placement.preview(expanded), CGRect(x: 0, y: 22.5, width: 120, height: 67.5))
        let shrunk = placement.adjusting(centered, translation: CGSize(width: -200, height: 200), grip: .topRight)
        let box = placement.preview(shrunk)
        XCTAssertEqual(box.minX, 40)
        XCTAssertEqual(box.maxY, 67.5)
        XCTAssertGreaterThan(box.width, 0)
        XCTAssertGreaterThan(box.height, 0)
        XCTAssertTrue(shrunk.valid)
    }

    func testEditingCopiedAlternateAndSecondPressDoesNotReplaceFirstPress() {
        let alternate = WorkspaceAlternate(source: "other", displayName: "Monitor", step: centered)
        var entry = WorkspaceEntry(steps: [centered, WorkspaceStep()], alternates: [alternate])
        let second = entry.steps[1].id
        entry[editorStep: alternate.id] = placement.adjusting(centered, translation: CGSize(width: 16, height: 9))
        entry[editorStep: second].width = "24%"
        XCTAssertEqual(entry[editorStep: nil], centered)
        XCTAssertEqual(entry.steps[1].width, "24%")
        XCTAssertEqual(entry.alternates[0].step.x, "35%")
        XCTAssertEqual(entry.alternates[0].step.y, "35%")
        XCTAssertTrue(entry.valid)
    }

    func testNoOpDoesNotRewriteUnitsOrRestorationSteps() {
        XCTAssertEqual(placement.adjusting(centered, translation: .zero), centered)
        let restore = WorkspaceStep(kind: .restore)
        XCTAssertEqual(placement.adjusting(restore, translation: CGSize(width: 40, height: 20)), restore)
    }
}
