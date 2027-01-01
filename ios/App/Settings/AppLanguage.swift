import Foundation

/// The language of the app, apart from that of the phone. It is kept where iOS keeps its own setting for an app, so both
/// always agree. iOS reads it when the app starts.
enum AppLanguage {
    private static let key = "AppleLanguages"

    /// Each in its own words, so that everyone finds theirs.
    static let all: [(code: String, name: String)] = [("en", "English"), ("ar", "العربية"), ("es", "Español"), ("fr", "Français"), ("de", "Deutsch"), ("it", "Italiano"), ("ja", "日本語"), ("ko", "한국어")]

    /// Empty: that of the phone.
    static var chosen: String {
        get {
            let own = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?[key] as? [String]
            return own?.first.flatMap { first in all.first { first == $0.code || first.hasPrefix($0.code + "-") }?.code } ?? ""
        }
        set {
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: key) } else { UserDefaults.standard.set([newValue], forKey: key) }
        }
    }

    /// At the start of the app, so that both change at the same time.
    static func tellTheShareSheet() {
        if chosen.isEmpty { try? FileManager.default.removeItem(at: SharedPaths.language) } else { try? Data(chosen.utf8).write(to: SharedPaths.language) }
    }

    /// The app is still in another language than it will be after the next start.
    static var waitsForStart: Bool {
        Bundle.preferredLocalizations(from: all.map(\.code), forPreferences: UserDefaults.standard.stringArray(forKey: key)).first != Bundle.main.preferredLocalizations.first
    }
}
