import XCTest
import SwiftUI
@testable import Paneo

@MainActor
final class PaneIntegrationTests: XCTestCase {
    func testEveryPublishedNameResolvesToOneCommand() throws {
        let catalog = PaneCommands.shared
        let actual = catalog.all
        XCTAssertEqual(WindowAction.active.count,144)
        for action in WindowAction.active {
            let item = try XCTUnwrap(catalog.find(PaneCommand.slug(action.name)))
            XCTAssertEqual(item.action,action)
            XCTAssertFalse(item.title.isEmpty)
        }
        let expected = """
        almost-maximize app-left-half app-next-display app-prev-display app-right-half bottom-center-left-eighth bottom-center-left-sixteenth bottom-center-left-twelfth bottom-center-ninth bottom-center-right-eighth bottom-center-right-sixteenth bottom-center-right-twelfth bottom-center-sixth bottom-half bottom-left bottom-left-eighth bottom-left-ninth bottom-left-sixteenth bottom-left-sixth bottom-left-third bottom-left-twelfth bottom-right bottom-right-eighth bottom-right-ninth bottom-right-sixteenth bottom-right-sixth bottom-right-third bottom-right-twelfth bottom-vertical-third bottom-vertical-two-thirds cascade-active-app cascade-all cascade-app center center-half center-prominently center-third center-three-fourths center-two-thirds close cycle-stashed double-height-down double-height-up double-width-left double-width-right fill-bottom-left fill-bottom-right fill-left fill-right fill-top-left fill-top-right first-fifth first-fourth first-sixth first-third first-three-fourths first-two-thirds fourth-fifth fullscreen halve-height-down halve-height-up halve-width-left halve-width-right hide-app larger larger-height larger-width last last-fifth last-fourth last-sixth last-third last-three-fourths last-two-thirds left-and-quarters left-half lower-middle-center-left-sixteenth lower-middle-center-right-sixteenth lower-middle-left-sixteenth lower-middle-right-sixteenth maximize maximize-height maximize-width middle-center-left-twelfth middle-center-ninth middle-center-right-twelfth middle-left-ninth middle-left-twelfth middle-right-ninth middle-right-twelfth middle-vertical-third minimize move-down move-left move-right move-up next-display next-display-centered next-display-ratio next-space nudge-down nudge-left nudge-right nudge-up prev-display-centered prev-display-ratio prev-space previous-display quit-app reasonable-size reflow-pin restore reveal-desktop-edge right-and-quarters right-half second-fifth second-fourth smaller smaller-height smaller-width snap-bottom-left snap-bottom-right snap-top-left snap-top-right specified stash-all stash-all-but-front stash-down stash-left stash-right stash-up third-fifth third-fourth tidy tile-active-app tile-all tile1x2 tile1x3 tile1x4 tile2x1 tile2x2 tile2x3 toggle-stashed top-center-left-eighth top-center-left-sixteenth top-center-left-twelfth top-center-ninth top-center-right-eighth top-center-right-sixteenth top-center-right-twelfth top-center-sixth top-half top-left top-left-eighth top-left-ninth top-left-sixteenth top-left-sixth top-left-third top-left-twelfth top-right top-right-eighth top-right-ninth top-right-sixteenth top-right-sixth top-right-third top-right-twelfth top-vertical-third top-vertical-two-thirds unstash unstash-all upper-center upper-middle-center-left-sixteenth upper-middle-center-right-sixteenth upper-middle-left-sixteenth upper-middle-right-sixteenth pin
        """.split(separator:" ").map(String.init)
        for name in expected {
            XCTAssertNotNil(catalog.find(name),"No handler for \(name)")
        }
        XCTAssertEqual(Set(actual.map(\.key)).count,actual.count)
        XCTAssertEqual(Set(actual.map(\.id)).count,actual.count)
        print("Paneo catalog: \(actual.count) unique commands, \(expected.count) Pro URL names")
    }

    func testLinkParserRejectsAmbiguousOrUnknownParameters() throws {
        for url in ["paneo://execute-action?name=left-half&name=tile-all","paneo://execute-action?name=",
                    "paneo://user@execute-action?name=left-half","paneo://execute-task?name=ignore-app&app-bundle-id=",
                    "paneo://execute-layout?name=work#bad","rectangle://execute-action?name=left-half","paneo://unrecognized?name=foo"] {
            XCTAssertNil(PaneLink(try XCTUnwrap(URL(string:url))),url)
        }
        XCTAssertEqual(PaneLink(try XCTUnwrap(URL(string:"paneo://execute-layout?name=My%20Studio")))?.name,"My Studio")
    }

    func testHistorySupportsGroupsBoundedUndoAndBranching() {
        var stack = ReversibleStack<[Int]>(capacity:2)
        stack.record([0]); stack.record([1,2]); stack.record([3,4])
        XCTAssertEqual(stack.take(redo:false),[3,4])
        stack.putBack([5,6],redo:false)
        XCTAssertEqual(stack.take(redo:true),[5,6])
        stack.putBack([3,4],redo:true)
        XCTAssertEqual(stack.take(redo:false),[3,4])
        stack.putBack([7],redo:false)
        stack.record([8])
        XCTAssertNil(stack.take(redo:true))
        XCTAssertEqual(stack.take(redo:false),[8])
        XCTAssertEqual(stack.take(redo:false),[1,2])
        XCTAssertNil(stack.take(redo:false))
    }

    func testHoverAndEscDoNotChangeMaximizeHistory() throws {
        let history = AppDelegate.windowHistory
        let id = CGWindowID.max - 1
        let old = Defaults.repeatedMaximizeRestoresPrevious.enabled
        let previous = history.preMaximizeRects[id]
        defer {
            Defaults.repeatedMaximizeRestoresPrevious.enabled = old
            history.preMaximizeRects[id] = previous
        }
        Defaults.repeatedMaximizeRestoresPrevious.enabled = true
        history.preMaximizeRects[id] = CGRect(x:2,y:4,width:500,height:300)
        let screens = try XCTUnwrap(ScreenDetection().detectScreens(using:nil))
        let params = WindowCalculationParameters(window:Window(id:id, rect:CGRect(x:100,y:140,width:360,height:320)),
                                                usableScreens:screens,action:.maximize,lastAction:nil,ignoreTodo:false)
        let calculation = try XCTUnwrap(WindowCalculationFactory.calculationsByAction[.maximize])
        XCTAssertNotNil(calculation.preview(params))
        XCTAssertEqual(history.preMaximizeRects[id],CGRect(x:2,y:4,width:500,height:300))
        _ = calculation.calculate(params)
        XCTAssertEqual(history.preMaximizeRects[id],params.window.rect)
    }

    func testTwentyDisplayReconnectionsAndThousandOperations() throws {
        let primary = CGRect(x:0,y:33,width:1512,height:874)
        let portrait = CGRect(x:-1080,y:-680,width:1080,height:1920)
        let above = CGRect(x:220,y:-1440,width:2560,height:1440)
        let combined = primary.union(portrait).union(above)
        let target = CGSize(width:610,height:300)
        let left = DisplayMapGeometry.project(portrait,from:combined,into:target,padding:12)
        let right = DisplayMapGeometry.project(primary,from:combined,into:target,padding:12)
        XCTAssertEqual(left.maxX,right.minX,accuracy:0.01)
        XCTAssertGreaterThan(left.height,left.width)
        XCTAssertNil(DeskGeometry.recover(.null,on:[primary]))
        for index in 0..<20 {
            let displays = index % 2 == 0 ? [primary,portrait,above] : [primary]
            for step in 0..<50 {
                let initial = CGRect(x:CGFloat(-1300 + step*97),y:CGFloat(-1300 + index*121),
                                     width:CGFloat(420+step*45),height:CGFloat(400+step*28))
                let recovered = try XCTUnwrap(DeskGeometry.recover(initial,on:displays))
                XCTAssertTrue(displays.contains { $0.contains(recovered) })
                XCTAssertTrue(DeskGeometry.hasHandle(recovered,on:displays))
                XCTAssertEqual(DeskGeometry.recover(recovered,on:displays),recovered)
            }
        }
    }

    func testSettingsSectionsRenderAtDesktopSize() throws {
        let wc = SettingsWindowController()
        let window = try XCTUnwrap(wc.window)
        let root = try XCTUnwrap(window.contentView)
        window.orderFrontRegardless()
        defer { window.close() }
        let folder = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("work/screens",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        for section in PaneSection.allCases {
            window.appearance = NSAppearance(named: [.snap,.stash,.general].contains(section) ? .darkAqua:.aqua)
            NotificationCenter.default.post(name:.paneoSection,object:section)
            RunLoop.main.run(until: Date().addingTimeInterval(0.13))
            root.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(root.bounds.width,800)
            let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in:root.bounds))
            root.cacheDisplay(in:root.bounds,to:bitmap)
            let data = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
            XCTAssertGreaterThan(data.count,10000)
            try data.write(to:folder.appendingPathComponent(section.id+".png"))
        }
        let palette = NSHostingView(rootView:PaneMapView(model:MapState(target:nil)))
        XCTAssertGreaterThan(palette.fittingSize.height,350)
    }
}
