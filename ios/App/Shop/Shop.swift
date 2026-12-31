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
    /// False once the subscription is canceled; it stays open until its time is over.
    private(set) var renews = true
    /// nil until the App Store answered; empty when it did not.
    private(set) var offers: [PlanOffer]?
    private var products: [Product] = []
    let free: FreePhotos
    private var updates: Task<Void, Never>?
    /// The App Store needs a moment to list a new purchase; until then it counts without that.
    private var justBought: (transaction: Transaction, until: Date)?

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
        let isValid = transaction.revocationDate == nil && transaction.expirationDate ?? .distantFuture > .now
        justBought = isValid ? (transaction, .now + 10) : nil
        await refresh()
    }

    /// Throws when the App Store could not be asked: then nobody knows that there is no purchase.
    func restore() async throws {
        do { try await AppStore.sync() } catch {
            await refresh()
            if !isPaid { throw error }
        }
        await refresh()
    }

    func refresh() async {
        var now: Set<Plan> = [], renewals: [Bool] = []
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, let plan = Plan(rawValue: transaction.productID) {
                now.insert(plan)
                if plan != .lifetime { renewals.append((try? await transaction.subscriptionStatus?.renewalInfo.payloadValue.willAutoRenew) ?? true) }
            }
        }
        if let justBought, justBought.until > .now, let plan = Plan(rawValue: justBought.transaction.productID) { now.insert(plan) }
        plans = now
        renews = renewals.isEmpty || renewals.contains(true)
        isPaid = !now.isEmpty
        UserDefaults.standard.set(isPaid, forKey: "isPaid")
        free.setPaid(isPaid)
    }
}
