import Foundation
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
        await shop.refresh()
        #expect(shop.isPaid && shop.plans == [.month])
        try session.expireSubscription(productIdentifier: Plan.month.rawValue)
        await shop.refresh()
        #expect(!shop.isPaid)
        session.clearTransactions()
    }

    @Test func onePaymentStays() async throws {
        let session = try session()
        let shop = try await shop()
        try await session.buyProduct(identifier: Plan.lifetime.rawValue)
        await shop.refresh()
        #expect(shop.isPaid && shop.plans == [.lifetime])
        session.clearTransactions()
    }
}
