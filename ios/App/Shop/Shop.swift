import LocalFlowCore
import StoreKit

/// What can be bought. The names are those in App Store Connect.
enum Plan: String, CaseIterable, Identifiable {
    case month = "com.zigzag.localflow.month", year = "com.zigzag.localflow.year", lifetime = "com.zigzag.localflow.lifetime"
    var id: String { rawValue }
}

/// A plan with its price in the person's own currency.
struct PlanOffer: Identifiable, Equatable {
    let plan: Plan
    let price: String
    var id: Plan { plan }
}

/// The free photos, and what was bought to send more. Apple keeps the purchases; nothing is stored about them.
@MainActor @Observable final class Shop {
    private(set) var isPaid: Bool
    private(set) var plans: Set<Plan> = []
    /// nil until the App Store answered; empty when it did not.
    private(set) var offers: [PlanOffer]?
    private var products: [Product] = []
    let free: FreePhotos
    private var updates: Task<Void, Never>?

    init(folder: URL = SharedPaths.container) {
        free = FreePhotos(file: folder.appending(path: "free.txt"), used: Keychain.freeUsed()) { try? Keychain.setFreeUsed($0) }
        isPaid = UserDefaults.standard.bool(forKey: "isPaid") // until the App Store's own answer, a moment later
        free.setPaid(isPaid)
        updates = Task { [weak self] in
            await self?.refresh()
            for await update in Transaction.updates { // also renewals, refunds, and purchases a parent approved
                if case .verified(let transaction) = update { await self?.take(transaction) } else { await self?.refresh() }
            }
        }
    }

    func loadOffers() async {
        offers = nil
        products = (try? await Product.products(for: Plan.allCases.map(\.rawValue))) ?? []
        offers = Plan.allCases.compactMap { plan in products.first { $0.id == plan.rawValue }.map { PlanOffer(plan: plan, price: $0.displayPrice) } }
    }

    func product(_ plan: Plan) -> Product? { products.first { $0.id == plan.rawValue } }

    func take(_ transaction: Transaction) async {
        await transaction.finish()
        await refresh(with: transaction)
    }

    /// Throws when the App Store could not be asked: then nobody knows that there is no purchase.
    func restore() async throws {
        do { try await AppStore.sync() } catch {
            await refresh()
            if !isPaid { throw error }
        }
        await refresh()
    }

    /// The App Store needs a moment to list a new purchase, so the one just made counts without it: who paid must
    /// not wait.
    func refresh(with new: Transaction? = nil) async {
        var now: Set<Plan> = []
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, let plan = Plan(rawValue: transaction.productID) { now.insert(plan) }
        }
        if let new, new.revocationDate == nil, new.expirationDate ?? .distantFuture > .now, let plan = Plan(rawValue: new.productID) { now.insert(plan) }
        plans = now
        isPaid = if now.isEmpty { await Self.isUnlockedForTests() } else { true }
        UserDefaults.standard.set(isPaid, forKey: "isPaid")
        free.setPaid(isPaid)
    }

    // MARK: - for the test builds, gone with the lab

    static let testKey = "labUnlocked"

    /// Never in the App Store: there the environment is production.
    private static func isUnlockedForTests() async -> Bool {
        guard UserDefaults.standard.bool(forKey: testKey), case .verified(let app)? = try? await AppTransaction.shared else { return false }
        return app.environment != .production
    }
}
