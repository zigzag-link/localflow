import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import LocalFlow

/// Buys from Apple's test shop on the simulator.
@MainActor @Suite(.serialized) struct ShopTests {
    private func session() throws -> SKTestSession {
        let session = try SKTestSession(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Shop.storekit"))
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        return session
    }

    private func shop() async throws -> Shop {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let shop = Shop(folder: folder)
        await shop.refresh()
        return shop
    }

    /// The test shop may need a moment before it lists a purchase.
    private func bought(_ shop: Shop) async throws -> Set<Plan> {
        for i in 0..<50 {
            await shop.refresh()
            if shop.isPaid {
                print("ShopTests: listed after \(i) tries")
                return shop.plans
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        for await entitlement in Transaction.currentEntitlements {
            if case .unverified(let transaction, let error) = entitlement { Issue.record("\(transaction.productID) is not verified: \(error)") }
        }
        return []
    }

    @Test func everyPlanIsForSale() async throws {
        let session = try session()
        let shop = try await shop()
        await shop.loadOffers()
        #expect(shop.offers?.map(\.plan) == [.month, .year, .lifetime])
        #expect(!shop.isPaid)
        session.clearTransactions()
    }

    @Test func aSubscriptionOpensAndEnds() async throws {
        let session = try session()
        let shop = try await shop()
        try await session.buyProduct(identifier: Plan.month.rawValue)
        #expect(try await bought(shop) == [.month] && shop.isPaid)
        try session.expireSubscription(productIdentifier: Plan.month.rawValue)
        for i in 0..<200 { // the end is listed late too
            await shop.refresh()
            guard shop.isPaid else { print("ShopTests: ended after \(i) tries"); break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!shop.isPaid)
        session.clearTransactions()
    }

    /// Seen on the simulator: right after a purchase the App Store does not list it yet.
    @Test func aPurchaseOpensAtOnce() async throws {
        let session = try session()
        let shop = try await shop()
        await shop.take(try await session.buyProduct(identifier: Plan.year.rawValue))
        #expect(shop.isPaid && shop.plans == [.year])
        session.clearTransactions()
    }

    /// Canceled, but paid until the end: nobody is told to cancel again.
    @Test func aCanceledSubscriptionDoesNotRenew() async throws {
        let session = try session()
        let shop = try await shop()
        let transaction = try await session.buyProduct(identifier: Plan.month.rawValue)
        #expect(try await bought(shop) == [.month] && shop.renews)
        try session.disableAutoRenewForTransaction(identifier: UInt(transaction.id))
        for _ in 0..<100 where shop.renews {
            await shop.refresh()
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!shop.renews && shop.isPaid)
        session.clearTransactions()
    }

    /// Coming back to the app asks the App Store again, which may not list the purchase yet.
    @Test func aNewPurchaseSurvivesAnotherLook() async throws {
        let session = try session()
        let shop = try await shop()
        await shop.take(try await session.buyProduct(identifier: Plan.lifetime.rawValue))
        async let one: Void = shop.refresh()
        async let two: Void = shop.refresh()
        _ = await (one, two)
        #expect(shop.isPaid && shop.plans == [.lifetime])
        session.clearTransactions()
    }

    @Test func onePaymentStays() async throws {
        let session = try session()
        let shop = try await shop()
        try await session.buyProduct(identifier: Plan.lifetime.rawValue)
        #expect(try await bought(shop) == [.lifetime] && shop.isPaid)
        session.clearTransactions()
    }
}
