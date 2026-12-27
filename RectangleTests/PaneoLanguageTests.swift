import XCTest
@testable import Paneo

final class PaneoLanguageTests: XCTestCase {
    private func bundle(_ language: String) throws -> Bundle {
        let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    func testAppLanguageOnlyOverridesPrivateDomain() throws {
        let domain = "PaneoLanguageTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let global = defaults.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
        XCTAssertEqual(PaneoLanguage.selection(defaults: defaults, domain: domain), .system)
        for choice in [PaneoLanguage.russian, .english, .system] {
            choice.persist(in: defaults)
            XCTAssertEqual(PaneoLanguage.selection(defaults: defaults, domain: domain), choice)
        }
        XCTAssertNil(defaults.persistentDomain(forName: domain)?["AppleLanguages"])
        XCTAssertEqual(defaults.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String], global)
    }

    func testBilingualMenuAndSettingsResolveInCompiledResources() throws {
        let ru = try bundle("ru")
        let en = try bundle("en")
        let key = "Layout Helper"
        XCTAssertEqual(ru.localizedString(forKey: key, value: nil, table: "Localizable"), "Помощник раскладки")
        XCTAssertEqual(en.localizedString(forKey: key, value: nil, table: "Localizable"), "Layout Helper")
        XCTAssertEqual(ru.localizedString(forKey: "YRC-4a-xGg.title", value: nil, table: "Main"), "Настройки…")
        XCTAssertEqual(en.localizedString(forKey: "YRC-4a-xGg.title", value: nil, table: "Main"), "Settings…")
        XCTAssertEqual(ru.localizedString(forKey: "Language | Язык", value: nil, table: "Paneo"), "Язык")
        XCTAssertEqual(en.localizedString(forKey: "Language | Язык", value: nil, table: "Paneo"), "Language")
        XCTAssertEqual(PaneoLanguage.text("Left", "Влево", bundle: ru), "Влево")
        XCTAssertEqual(PaneoLanguage.text("Left", "Слева", bundle: ru), "Слева")
    }

    func testRussianFormatPreservesTwoApplicationArguments() throws {
        let key = "An external source asked Paneo to perform \"%@\" on app bundle id \"%@\". Allow?"
        let format = try bundle("ru").localizedString(forKey: key, value: nil, table: "Localizable")
        let message = String(format: format, "left-half", "test.application")
        XCTAssertTrue(message.contains("«left-half»"))
        XCTAssertTrue(message.contains("«test.application»"))
    }
}
