import AppKit

enum PaneoLanguage: String, CaseIterable {
    case system, english = "en", russian = "ru"

    // Read only the app domain: stringArray(forKey:) would include macOS's
    // global AppleLanguages list and misreport System as an explicit choice.
    static func selection(defaults: UserDefaults, domain: String) -> PaneoLanguage {
        guard let languages = defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String],
              let language = languages.first else { return .system }
        switch Locale(identifier: language).language.languageCode?.identifier {
        case "ru": return .russian
        case "en": return .english
        default: return .system
        }
    }

    static var selected: PaneoLanguage {
        guard let domain = Bundle.main.bundleIdentifier else { return .system }
        return selection(defaults: .standard, domain: domain)
    }

    static let atLaunch = selected

    func persist(in defaults: UserDefaults) {
        if self == .system {
            defaults.removeObject(forKey: "AppleLanguages")
        } else {
            defaults.set([rawValue], forKey: "AppleLanguages")
        }
    }

    var title: String {
        switch self {
        case .system: return paneText("System", "Как в системе")
        case .english: return "English"
        case .russian: return "Русский"
        }
    }

    static func text(_ en: String, _ ru: String, bundle: Bundle = .main) -> String {
        // A label like "Left" has different translations depending on whether
        // it's a direction or a screen edge. Keep distinct pairs separate.
        let language = bundle.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return bundle.localizedString(forKey: en + " | " + ru,
                                      value: language.hasPrefix("ru") ? ru : en,
                                      table: "Paneo")
    }
}
