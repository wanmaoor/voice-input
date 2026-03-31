import Foundation

final class LanguageManager {

    static let shared = LanguageManager()

    let languages: [(name: String, locale: String)] = [
        ("简体中文", "zh-CN"),
        ("繁體中文", "zh-TW"),
        ("English", "en-US"),
        ("日本語", "ja-JP"),
        ("한국어", "ko-KR"),
    ]

    private let defaultsKey = "selectedLanguageIndex"

    var selectedIndex: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: defaultsKey)
            return (0..<languages.count).contains(stored) ? stored : 0
        }
        set {
            let clamped = max(0, min(newValue, languages.count - 1))
            UserDefaults.standard.set(clamped, forKey: defaultsKey)
        }
    }

    var currentLocaleIdentifier: String {
        languages[selectedIndex].locale
    }

    var currentLocale: Locale {
        Locale(identifier: languages[selectedIndex].locale)
    }

    var currentLocaleName: String {
        languages[selectedIndex].name
    }

    private init() {}
}
