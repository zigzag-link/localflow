import Foundation
import Testing

/// Reads the source catalogs: Xcode compiles them away, and a simulator test can read the runner's disk.
struct StringCatalog: Decodable {
    struct Entry: Decodable {
        var localizations: [String: Localization]?
        var shouldTranslate: Bool?
    }
    struct Localization: Decodable {}
    var strings: [String: Entry]

    static func load(_ name: String) throws -> StringCatalog {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "App/Resources/\(name).xcstrings")
        return try JSONDecoder().decode(StringCatalog.self, from: Data(contentsOf: file))
    }

    func keysMissing(language: String) -> [String] {
        strings.filter { $0.value.shouldTranslate != false && $0.value.localizations?[language] == nil }.map(\.key).sorted()
    }
}

@Test(arguments: ["Localizable", "InfoPlist"])
func everyKeyIsInEveryLanguage(_ name: String) throws {
    let catalog = try StringCatalog.load(name)
    #expect(!catalog.strings.isEmpty)
    let languages = Bundle.main.localizations.filter { $0 != "en" && $0 != "Base" }
    #expect(Set(languages) == ["ar", "es", "fr", "de", "it", "ja", "ko"])
    for language in languages { #expect(catalog.keysMissing(language: language) == [], "\(language)") }
}

/// Text written in the views must be in the catalog, or phones in the other languages show it in English.
@Test func everyTextInTheViewsIsInTheCatalog() throws {
    let ios = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let known = Set(try StringCatalog.load("Localizable").strings.keys)
    let files = try ["App", "Share"].map { try #require(FileManager.default.enumerator(at: ios.appending(path: $0), includingPropertiesForKeys: nil)) }.joined()
    let text = #/(?:Text|Button|Label|PrimaryButton|Section|TextField|ShareLink|NavigationLink|ContentUnavailableView|navigationTitle|confirmationDialog|show|LabeledContent|Toggle|LocalizedStringResource|Card|CardAction|HeroButton|SecondaryButton|Chip|Note|EmptyRow|Tab|WayTile|Picker|Link|IconButton)\("([^"\\]+)"/#
    var missing: [String] = []
    for case let file as URL in files where file.pathExtension == "swift" {
        for match in try String(contentsOf: file, encoding: .utf8).matches(of: text) where !known.contains(String(match.1)) {
            missing.append("\(file.lastPathComponent): \(match.1)")
        }
    }
    #expect(missing == [])
}
