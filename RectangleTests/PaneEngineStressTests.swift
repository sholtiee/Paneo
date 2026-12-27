import XCTest
@testable import Paneo

final class PaneEngineStressTests: XCTestCase {
    // Far from the physical displays so the host Dock can't alter these bounds.
    private let landscape = TestScreen(CGRect(x: 0, y: -12000, width: 1920, height: 1200))
    private let portrait = TestScreen(CGRect(x: -1200, y: -12360, width: 1200, height: 1920))

    override func setUp() {
        super.setUp()
        let settings: [(Default, CodableDefault)] = [
            (Defaults.useCursorScreenDetection, .init(bool: false)),
            (Defaults.moveCursorAcrossDisplays, .init(int: 2)),
            (Defaults.moveCursor, .init(int: 2)),
            (Defaults.subsequentExecutionMode, .init(int: SubsequentExecutionMode.none.rawValue)),
            (Defaults.cooperativeCornerResize, .init(bool: false)),
            (Defaults.experimentalWindowAnimations, .init(bool: false)),
            (Defaults.horizontalSplitRatio, .init(float: 50)),
            (Defaults.verticalSplitRatio, .init(float: 50)),
            (Defaults.halvesPreserveOtherAxisSize, .init(bool: false)),
            (Defaults.repeatedMaximizeRestoresPrevious, .init(bool: false)),
            (Defaults.attemptMatchOnNextPrevDisplay, .init(int: 2)),
            (Defaults.centerAcrossDisplays, .init(int: 2)),
            (Defaults.autoMaximize, .init(int: 1)),
            (Defaults.cyclingOverlapOffset, .init(int: 2)),
            (Defaults.combinedDisplayMode, .init(int: 2)),
            (Defaults.todo, .init(int: 2)),
            (Defaults.todoSidebarWidth, .init(float: 0.25)),
            (Defaults.gapSize, .init(float: 0)),
            (Defaults.stageSize, .init(float: 0)),
            (Defaults.screenEdgeGapLeft, .init(float: 0)),
            (Defaults.screenEdgeGapRight, .init(float: 0)),
            (Defaults.screenEdgeGapTop, .init(float: 0)),
            (Defaults.screenEdgeGapBottom, .init(float: 0))
        ]
        let defaults = UserDefaults.standard
        let saved = settings.map { ($0.0, $0.0.toCodable(), defaults.object(forKey: $0.0.key)) }
        let logging = Logger.logging
        addTeardownBlock {
            Logger.logging = logging
            for (setting, value, stored) in saved {
                setting.load(from: value)
                defaults.set(stored, forKey: setting.key)
            }
        }
        Logger.logging = false
        settings.forEach { $0.0.load(from: $0.1) }
    }

    func testThousandConsecutiveCommandsCompleteOnceAndRestoreWithoutDrift() {
        let history = WindowHistory()
        let manager = WindowManager(screenDetection: Detection([portrait, landscape]),
                                    windowHistory: history, delegateProviders: [])
        let id: CGWindowID = 940_001
        // Expected positions are local offsets from the top left in AX coordinates.
        func box(_ display: NSScreen, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            let frame = display.frame.screenFlipped
            return CGRect(x: frame.minX + x, y: frame.minY + y, width: w, height: h)
        }
        let initial = box(landscape, 137, 245, 732, 510)
        let window = TestWindow(initial)
        let steps: [(WindowAction, CGRect)] = [
            (.leftHalf, box(landscape, 0, 0, 960, 1200)),
            (.leftHalf, box(landscape, 0, 0, 960, 1200)), // already achieved
            (.rightHalf, box(landscape, 960, 0, 960, 1200)),
            (.bottomLeft, box(landscape, 0, 600, 960, 600)),
            (.bottomRight, box(landscape, 960, 600, 960, 600)),
            (.topRight, box(landscape, 960, 0, 960, 600)),
            (.topLeft, box(landscape, 0, 0, 960, 600)),
            (.center, box(landscape, 480, 300, 960, 600)),
            (.maximize, landscape.frame.screenFlipped),
            (.nextDisplay, portrait.frame.screenFlipped),
            (.topHalf, box(portrait, 0, 0, 1200, 960)),
            (.bottomHalf, box(portrait, 0, 960, 1200, 960)),
            (.rightHalf, box(portrait, 600, 0, 600, 1920)),
            (.leftHalf, box(portrait, 0, 0, 600, 1920)),
            (.topRight, box(portrait, 600, 0, 600, 960)),
            (.bottomLeft, box(portrait, 0, 960, 600, 960)),
            (.topLeft, box(portrait, 0, 0, 600, 960)),
            (.previousDisplay, box(landscape, 0, 0, 600, 960)),
            (.maximize, landscape.frame.screenFlipped),
            (.restore, initial)
        ]
        for index in 0..<1000 {
            let (action, expected) = steps[index % steps.count]
            let context = "Command \(index + 1): \(action)"
            var completions = 0
            manager.execute(ExecutionParameters(action, windowElement: window, windowId: id,
                                                preservesFocus: true, completion: {
                completions += 1
                XCTAssertEqual(window.frame, expected, context)
            }))
            XCTAssertEqual(completions, 1, context)
            XCTAssertEqual(window.frame, expected, context)
            XCTAssertEqual(history.restoreRects[id], initial, context)
            if action == .restore {
                XCTAssertNil(history.lastRectangleActions[id], context)
            } else {
                XCTAssertEqual(history.lastRectangleActions[id]?.rect, expected, context)
            }
        }
    }

    func testUpperTwoThirdsStayFlushWithTopEdgeOfOffsetPortraitDisplay() throws {
        let area = CGRect(x:-1201,y:403,width:1201,height:1921)
        let left = TopLeftThirdCalculation().portraitRect(area).rect
        let right = TopRightThirdCalculation().portraitRect(area).rect
        XCTAssertEqual(left,CGRect(x:-1201,y:1044,width:600,height:1280))
        XCTAssertEqual(right,CGRect(x:-600,y:1044,width:600,height:1280))
    }

    func testEveryRegisteredCalculationFitsItsDestinationInBothOrientations() throws {
        // Keep all nine numbered targets distinct from the source display.
        let targets = (1...9).map { index in
            TestScreen(CGRect(x: CGFloat(index) * 1920, y: -12000, width: 1920, height: 1200))
        }
        let calculations = WindowCalculationFactory.calculationsByAction
        XCTAssertFalse(calculations.isEmpty)
        for source in [landscape, portrait] {
            let screens = targets + [source]
            let usable = UsableScreens(currentScreen: source,
                                       adjacentScreens: AdjacentScreens(prev: targets[8], next: targets[0]),
                                       numScreens: screens.count, screensOrdered: screens)
            let start = CGRect(x: source.frame.midX - 180, y: source.frame.midY - 144, width: 360, height: 288)
            for (action, calculation) in calculations {
                let context = "\(action) on \(source.frame)"
                let params = WindowCalculationParameters(window: Window(id: nil, rect: start),
                                                         usableScreens: usable, action: action,
                                                         lastAction: nil, ignoreTodo: true)
                let preview = try XCTUnwrap(calculation.preview(params), context)
                let result = try XCTUnwrap(calculation.calculate(params), context)
                let destination = action.displayIndex.map { targets[$0] }
                    ?? (action == .nextDisplay ? targets[0] : action == .previousDisplay ? targets[8] : source)
                XCTAssertTrue(result.screen === destination, context)
                XCTAssertTrue(preview.screen === destination, context)
                XCTAssertEqual(preview.rect, result.rect, context)
                XCTAssertGreaterThan(result.rect.size.width, 0, context)
                XCTAssertGreaterThan(result.rect.size.height, 0, context)
                XCTAssertTrue(destination.frame.contains(result.rect), "\(context): \(result.rect)")
            }
        }
    }

    private final class TestScreen: NSScreen {
        private let bounds: CGRect
        init(_ bounds: CGRect) {
            self.bounds = bounds
            super.init()
        }
        override var frame: NSRect { bounds }
        override var visibleFrame: NSRect { bounds }
        override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }
        override var hash: Int { ObjectIdentifier(self).hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as AnyObject?) === self }
    }

    private final class Detection: ScreenDetection {
        private let screens: [NSScreen]
        init(_ screens: [NSScreen]) { self.screens = screens }

        override func detectScreens(using frontmostWindowElement: AccessibilityElement?) -> UsableScreens? {
            guard let frame = frontmostWindowElement?.frame.screenFlipped,
                  let current = screens.first(where: { $0.frame.contains(frame) }),
                  let other = screens.first(where: { $0 !== current }) else { return nil }
            return UsableScreens(currentScreen: current, adjacentScreens: AdjacentScreens(prev: other, next: other),
                                 numScreens: screens.count, screensOrdered: screens)
        }
    }

    private final class TestWindow: AccessibilityElement {
        private var storedFrame: CGRect
        init(_ frame: CGRect) {
            storedFrame = frame
            super.init(AXUIElementCreateSystemWide())
        }
        override var frame: CGRect { storedFrame }
        override var isSheet: Bool? { false }
        override var isSystemDialog: Bool? { false }
        override var minimumSize: CGSize? { nil }
        override func getWindowId() -> CGWindowID? { nil }
        override func isResizable() -> Bool { true }
        override func bringToFront(force: Bool = false) {}
        override func setImmediateFrame(_ target: CGRect, from before: CGRect, sizeFirst: Bool,
                                        placement: ImmediateWindowPlacement? = nil) {
            storedFrame = target
        }
        override func setFrame(_ frame: CGRect, adjustSizeFirst: Bool = true, adjustPosition: Bool = true) {
            storedFrame = frame
        }
    }
}
