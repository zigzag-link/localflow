import LocalFlowCore
import SwiftUI

/// Whether the App Store has a newer version. Asked once a day, or when the person wants to know.
@MainActor @Observable final class Updates {
    enum State { case notAsked, asking, newest, noAnswer }
    private(set) var state = State.notAsked
    /// What the store had the last time it was asked, when that is newer than this app.
    private(set) var newer: StoreVersion?
    private let store: UserDefaults
    private let here: String
    private let ask: @Sendable () async throws -> StoreVersion?
    private static let found = "storeVersion", asked = "storeAskedAt"

    init(store: UserDefaults = .standard, here: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         ask: @escaping @Sendable () async throws -> StoreVersion? = { try await StoreVersion.newest(of: Bundle.main.bundleIdentifier ?? "") }) {
        self.store = store
        self.here = here
        self.ask = ask
        newer = store.data(forKey: Self.found).flatMap { try? JSONDecoder().decode(StoreVersion.self, from: $0) }.flatMap { $0.isNewer(than: here) ? $0 : nil }
    }

    func checkDaily(now: Date = .now) async {
        if let last = store.object(forKey: Self.asked) as? Date, last <= now, now.timeIntervalSince(last) < 86_400 { return }
        await check(now: now)
        state = .notAsked // nobody asked, so nothing is said but that there is a newer one
    }

    func check(now: Date = .now) async {
        guard state != .asking else { return }
        state = .asking
        do {
            let found = try await ask()
            store.set(now, forKey: Self.asked)
            store.set(found.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.found)
            newer = found.flatMap { $0.isNewer(than: here) ? $0 : nil }
            state = .newest
        } catch { state = .noAnswer }
    }
}

/// Names the newer version, and leads to it.
struct UpdateRow: View {
    let version: StoreVersion

    var body: some View {
        Beside {
            Avatar(systemImage: "arrow.down.app")
            Text("Version \(version.version) is in the App Store").font(.subheadline.weight(.semibold)).foregroundStyle(Color(.ink)).frame(maxWidth: .infinity, alignment: .leading)
            Link(destination: version.page) { Text("Update").font(.subheadline.weight(.semibold)).frame(minHeight: 44).contentShape(.rect) }
        }
    }
}
