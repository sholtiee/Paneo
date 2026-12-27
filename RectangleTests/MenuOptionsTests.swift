import AppKit
import XCTest
@testable import Paneo

@MainActor
final class MenuOptionsTests: XCTestCase {
    func testCustomizationRestoresOriginalItemsAndDoesNotDuplicateFavorites() throws {
        let options = PaneMenuOptions()
        let menu = NSMenu()
        let favorite = NSMenuItem()
        favorite.tag = 7105
        favorite.representedObject = try XCTUnwrap(PaneCommands.shared.find("left-half"))
        let action = NSMenuItem()
        action.representedObject = WindowAction.rightHalf
        let category = NSMenuItem()
        category.submenu = NSMenu()
        let child = NSMenuItem()
        child.representedObject = WindowAction.firstThird
        category.submenu?.addItem(child)
        category.isHidden = true
        let pin = NSMenuItem()
        pin.tag = 101
        let original = [favorite, action, .separator(), category, .separator(), pin, NSMenuItem()]
        for item in original { menu.addItem(item) }

        var prefs = PaneMenuPreferences(enabled: true)
        for group in PaneMenuGroup.allCases { prefs.placements[group.rawValue] = .hidden }
        prefs.placements["halves"] = .inline
        prefs.hidden = ["center-half", "top-half", "bottom-half"]
        for _ in 0..<2 {
            options.apply(prefs, to: menu)
            XCTAssertTrue(action.isHidden)
            XCTAssertTrue(category.isHidden)
            XCTAssertFalse(pin.isHidden)
            XCTAssertEqual(menu.items.compactMap { ($0.representedObject as? PaneCommand)?.id }, ["left-half", "right-half"])
        }

        prefs.placements["halves"] = .submenu
        options.apply(prefs, to: menu)
        let submenu = try XCTUnwrap(menu.items[1].submenu)
        XCTAssertEqual(submenu.items.compactMap { ($0.representedObject as? PaneCommand)?.id }, ["right-half"])
        options.apply(PaneMenuPreferences(), to: menu)
        XCTAssertEqual(menu.items, original)
        XCTAssertTrue(category.isHidden)
        XCTAssertFalse(action.isHidden)
        XCTAssertFalse(original[2].isHidden)
    }

    func testProfileVisibilityFollowsStableIDAfterRename() throws {
        let id = "layout:" + UUID().uuidString
        let renamed = PaneCommand(id: "layout:New name", title: "New name", stableID: id)
        let preferences = PaneMenuPreferences(enabled: true, hidden: [id])
        let decoded = PaneMenuPreferences.decode(try JSONEncoder().encode(preferences))
        XCTAssertFalse(decoded.includes(renamed))
        XCTAssertEqual(PaneMenuGroup.group(for: renamed), .layouts)
        XCTAssertEqual(PaneMenuPreferences.decode(Data([255])), PaneMenuPreferences())
    }
}
