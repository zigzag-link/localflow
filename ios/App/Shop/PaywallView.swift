import StoreKit
import SwiftUI

/// Asks to pay for more than the free photos.
struct PaywallSheet: View {
    let shop: Shop
    var waiting: WaitingSend?
    @Environment(\.dismiss) private var dismiss

    var body: some View { NavigationStack { Paywall(shop: shop, freeLeft: shop.free.left, waiting: waiting, close: { dismiss() }) } }
}

/// The plans, as a page of the app or in a sheet, and what happens on a tap.
struct Paywall: View {
    let shop: Shop
    /// Handed in: the shop does not tell when a photo was counted, and the page stays open.
    let freeLeft: Int
    /// The photos of a send that is waiting for this, and what to do then.
    var waiting: WaitingSend?
    /// nil when it is a page and not a sheet.
    var close: (() -> Void)?
    @State private var isBusy = false
    @State private var isDone = false
    @State private var problem: LocalizedStringResource?
    @Environment(\.purchase) private var purchase

    var body: some View {
        PaywallContent(offers: shop.offers, freeLeft: freeLeft, limit: shop.free.limit, chosen: waiting?.photos, others: waiting?.others ?? 0, isPaid: shop.isPaid, plans: shop.plans, renews: shop.renews, isBusy: isBusy, problem: problem,
                       buy: buy, sendFree: { waiting?.sendFree(); close?() }, restore: restore, refresh: { Task { await shop.refresh() } }, load: { Task { await shop.loadOffers() } }, close: close)
            .task { if shop.offers?.isEmpty != false { await shop.loadOffers() } } // the page is opened again and again
            .interactiveDismissDisabled(isBusy)
            .onChange(of: shop.plans) { problem = nil } // "waiting for approval" is over
            .onChange(of: shop.isPaid) { finish() } // also a purchase that was approved later
    }

    private func buy(_ plan: Plan) {
        guard let product = shop.product(plan) else { return }
        work {
            switch try await purchase(product) {
            case .success(let result): await shop.take(try result.payloadValue) // throws when it is not Apple's
            case .pending: problem = "The purchase is waiting for approval. It opens by itself afterwards."
            case .userCancelled: break
            @unknown default: break
            }
        }
    }

    private func restore() {
        work {
            do {
                try await shop.restore()
                if !shop.isPaid { problem = "No purchase was found on this Apple account." }
            } catch StoreKitError.userCancelled {} catch { problem = "The App Store could not be reached. Check the internet connection." }
        }
    }

    private func work(_ job: @escaping () async throws -> Void) {
        problem = nil
        isBusy = true
        Task {
            do { try await job() } catch { problem = "The purchase did not go through." }
            isBusy = false
        }
    }

    /// Once: the waiting send must not start twice.
    private func finish() {
        guard shop.isPaid else { return }
        problem = nil // the page stays
        guard !isDone else { return }
        isDone = true
        waiting?.sendAll()
        close?()
    }
}

/// A send that is larger than what is still free.
struct WaitingSend: Identifiable {
    let id = UUID()
    let photos: Int
    /// Files among them that are free whatever is left.
    var others = 0
    let sendAll: () -> Void
    let sendFree: () -> Void
}

struct PaywallContent: View {
    let offers: [PlanOffer]?
    let freeLeft: Int
    let limit: Int
    var chosen: Int?
    var others = 0
    var isPaid = false
    /// What was bought. Empty for a moment after the start, until the App Store answered.
    var plans: Set<Plan> = []
    var renews = true
    var isBusy = false
    var problem: LocalizedStringResource?
    var buy: (Plan) -> Void = { _ in }
    var sendFree: () -> Void = {}
    var restore: () -> Void = {}
    var refresh: () -> Void = {}
    var load: () -> Void = {}
    var close: (() -> Void)?
    @State private var managesSubscription = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Page {
            Hero {
                Image(systemName: isPaid ? "checkmark.seal.fill" : "infinity").font(.title.weight(.semibold)).accessibilityHidden(true)
                Text(isPaid ? "No limit" : "Send without a limit").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Group {
                    if isPaid { Text("Send as many photos and videos as you like.") } else if let chosen { Text("Free photos needed: \(chosen). Left: \(freeLeft).") } else { Text("\(freeLeft) of \(limit) free photos left") }
                }
                .foregroundStyle(.white.opacity(0.85))
                if !isPaid, chosen != nil {
                    if others > 0 { HeroButton("Send only what is free", systemImage: "paperplane", action: sendFree).padding(.top, 6) }
                    else if freeLeft > 0 { HeroButton("Send the first \(freeLeft) free", systemImage: "paperplane", action: sendFree).padding(.top, 6) }
                }
            }
            if let problem { Note(problem, .warning) }
            if isPaid {
                if !plans.isEmpty { owned }
                if !plans.isEmpty, !plans.contains(.lifetime), let offer = offers?.first(where: { $0.plan == .lifetime }) {
                    Card("Pay once instead") {
                        PlanRow(offer: offer, buy: buy)
                        if renews { Text(PlanText.both).font(.footnote).foregroundStyle(Color(.muted)) }
                    }
                }
            } else { forSale }
            VStack(alignment: .leading, spacing: 0) {
                if !isPaid {
                    Text("You pay through your Apple account. A subscription renews by itself unless you cancel it at least 24 hours before it ends, in the Settings of this iPhone.")
                        .font(.footnote).foregroundStyle(Color(.muted)).padding(.bottom, 6)
                    Button("Restore purchases", action: restore).fontWeight(.semibold).frame(minHeight: 44)
                }
                Link("Terms of use", destination: WebPage.terms).frame(minHeight: 44)
                Link("Privacy policy", destination: WebPage.privacy).frame(minHeight: 44)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(isBusy)
        .overlay { if isBusy { ProgressView().controlSize(.large) } }
        .navigationTitle(close == nil ? Text("Subscription") : Text(verbatim: "LocalFlow"))
        .navigationBarTitleDisplayMode(close == nil && !typeSize.isAccessibilitySize ? .automatic : .inline) // a large title does not wrap
        .toolbar { if let close { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close).disabled(isBusy) } } }
    }

    private var forSale: some View {
        Card("Plans") {
            if let offers {
                if offers.isEmpty {
                    Note("The prices could not be loaded. Check the internet connection.", .warning)
                    SecondaryButton("Try again", systemImage: "arrow.clockwise", action: load)
                } else { Rows(items: offers) { PlanRow(offer: $0, buy: buy) } }
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 60) }
        }
    }

    private var owned: some View {
        Card("Your plan") {
            Rows(items: Plan.allCases.filter(plans.contains)) { plan in
                VStack(alignment: .leading, spacing: 2) {
                    Text(PlanText.name(plan)).font(.headline).foregroundStyle(Color(.ink))
                    if plan == .lifetime { Text(PlanText.detail(plan)).font(.footnote).foregroundStyle(Color(.muted)) } // a subscription may be canceled already
                }
                .accessibilityElement(children: .combine)
            }
            if !plans.isDisjoint(with: [.month, .year]) {
                if renews, plans.contains(.lifetime) { Note(PlanText.both, .warning) }
                SecondaryButton("Manage subscription", systemImage: "creditcard") { managesSubscription = true }.manageSubscriptionsSheet(isPresented: $managesSubscription)
                    .onChange(of: managesSubscription) { if !managesSubscription { refresh() } }
            }
        }
    }
}

private struct PlanRow: View {
    let offer: PlanOffer
    let buy: (Plan) -> Void

    var body: some View {
        Button { buy(offer.plan) } label: {
            Beside {
                VStack(alignment: .leading, spacing: 2) {
                    Text(PlanText.name(offer.plan)).font(.headline).foregroundStyle(Color(.ink))
                    Text(PlanText.detail(offer.plan)).font(.footnote).foregroundStyle(Color(.muted))
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: offer.price)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(.brand(.fill), in: .rect(cornerRadius: 12))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

enum PlanText {
    static let both: LocalizedStringResource = "“For life” does not end your subscription. Cancel the subscription too, or it renews."

    static func name(_ plan: Plan) -> LocalizedStringResource {
        switch plan {
        case .month: "Monthly"
        case .year: "Yearly"
        case .lifetime: "For life"
        }
    }

    static func detail(_ plan: Plan) -> LocalizedStringResource {
        switch plan {
        case .month: "Renews every month until you cancel"
        case .year: "Renews every year until you cancel"
        case .lifetime: "One payment, not a subscription"
        }
    }
}
