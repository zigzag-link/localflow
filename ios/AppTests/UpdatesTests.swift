import Foundation
import LocalFlowCore
import Testing
@testable import LocalFlow

@MainActor @Suite struct UpdatesTests {
    private final class Store: @unchecked Sendable { var has: StoreVersion?; var asked = 0; var isAway = false }
    private let store = Store()
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!

    private func updates(here: String = "1.1") -> Updates {
        Updates(store: defaults, here: here) { [store] in
            store.asked += 1
            if store.isAway { throw URLError(.notConnectedToInternet) }
            return store.has
        }
    }

    @Test func aNewerVersionIsNamedUntilItIsHere() async {
        store.has = StoreVersion(version: "1.2", appID: 1)
        let updates = updates()
        await updates.checkDaily()
        #expect(updates.newer?.version == "1.2")
        #expect(self.updates().newer?.version == "1.2") // the next start, before anything was asked
        #expect(self.updates(here: "1.2").newer == nil)
    }

    @Test func itAsksOnceADay() async {
        let updates = updates(), start = Date()
        await updates.checkDaily(now: start)
        await updates.checkDaily(now: start + 80_000)
        #expect(store.asked == 1 && updates.newer == nil)
        await updates.checkDaily(now: start + 90_000)
        #expect(store.asked == 2)
        await updates.check(now: start + 90_001)
        #expect(store.asked == 3 && updates.state == .newest)
    }

    /// Without the internet it asks again the next time, and only speaks of it when the person asked.
    @Test func noAnswer() async {
        store.isAway = true
        let updates = updates()
        await updates.checkDaily()
        await updates.checkDaily()
        #expect(store.asked == 2 && updates.state == .notAsked)
        await updates.check()
        #expect(updates.state == .noAnswer)
    }
}

@Suite(.serialized) struct AppLanguageTests {
    @Test func theChoiceIsKeptAndTakenBack() {
        defer { AppLanguage.chosen = "" }
        let now = Bundle.main.preferredLocalizations.first!
        #expect(AppLanguage.chosen == "" && !AppLanguage.waitsForStart)
        let other = now == "ar" ? "ja" : "ar"
        AppLanguage.chosen = other
        #expect(AppLanguage.chosen == other && AppLanguage.waitsForStart)
        AppLanguage.chosen = now
        #expect(!AppLanguage.waitsForStart)
        AppLanguage.chosen = ""
        #expect(AppLanguage.chosen == "" && !AppLanguage.waitsForStart)
    }

    /// As the page of iOS for this app writes it.
    @Test func aRegionIsNotAnotherLanguage() {
        defer { AppLanguage.chosen = "" }
        UserDefaults.standard.set(["ar-EG", "en-EG"], forKey: "AppleLanguages")
        #expect(AppLanguage.chosen == "ar")
    }

    @Test func everyLanguageOfTheAppIsThere() { #expect(Set(AppLanguage.all.map(\.code)) == Set(Bundle.main.localizations.filter { $0 != "Base" })) }
}
