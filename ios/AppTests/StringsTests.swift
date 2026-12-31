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
func everyKeyHasArabic(_ name: String) throws {
    let catalog = try StringCatalog.load(name)
    #expect(!catalog.strings.isEmpty)
    #expect(catalog.keysMissing(language: "ar") == [])
}
