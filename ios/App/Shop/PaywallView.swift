import StoreKit
import SwiftUI

/// Asks to pay for more than the free photos.
struct PaywallSheet: View {
    let shop: Shop
    /// The photos of a send that is waiting for this, and what to do then.
    var waiting: WaitingSend?
    @State private var isBusy = false
    @State private var isDone = false
    @State private var problem: LocalizedStringResource?
    @Environment(\.purchase) private var purchase
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PaywallContent(offers: shop.offers, freeLeft: shop.free.left, limit: shop.free.limit, chosen: waiting?.photos, isBusy: isBusy, problem: problem,
                       buy: buy, sendFree: { waiting?.sendFree(); dismiss() }, restore: restore, load: { Task { await shop.loadOffers() } }, close: { dismiss() })
            .task { await shop.loadOffers() }
            .interactiveDismissDisabled(isBusy)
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
        guard shop.isPaid, !isDone else { return }
        isDone = true
        waiting?.sendAll()
        dismiss()
    }
}

/// A send that is larger than what is still free.
struct WaitingSend: Identifiable {
    let id = UUID()
    let photos: Int
    let sendAll: () -> Void
    let sendFree: () -> Void
}

struct PaywallContent: View {
    let offers: [PlanOffer]?
    let freeLeft: Int
    let limit: Int
    var chosen: Int?
    var isBusy = false
    var problem: LocalizedStringResource?
    var buy: (Plan) -> Void = { _ in }
    var sendFree: () -> Void = {}
    var restore: () -> Void = {}
    var load: () -> Void = {}
    var close: () -> Void = {}

    private static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    private static let privacy = URL(string: "https://github.com/zigzag-link/localflow/blob/master/PRIVACY.md")!

    var body: some View {
        NavigationStack {
            Page {
                Hero {
                    Image(systemName: "infinity").font(.title.weight(.semibold)).accessibilityHidden(true)
                    Text("Send without a limit").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Group {
                        if let chosen { Text("Free photos needed: \(chosen). Left: \(freeLeft).") } else { Text("\(freeLeft) of \(limit) free photos left") }
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    if chosen != nil, freeLeft > 0 { HeroButton("Send the first \(freeLeft) free", systemImage: "paperplane", action: sendFree).padding(.top, 6) }
                }
                if let problem { Note(problem, .warning) }
                Card("Plans") {
                    if let offers {
                        if offers.isEmpty {
                            Note("The prices could not be loaded. Check the internet connection.", .warning)
                            SecondaryButton("Try again", systemImage: "arrow.clockwise", action: load)
                        } else { Rows(items: offers) { PlanRow(offer: $0, buy: buy) } }
                    } else { ProgressView().frame(maxWidth: .infinity, minHeight: 60) }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("You pay through your Apple account. A subscription renews by itself unless you cancel it at least 24 hours before it ends, in the Settings of this iPhone.")
                    Button("Restore purchases", action: restore).frame(minHeight: 44)
                    Link("Terms of use", destination: Self.terms).frame(minHeight: 44)
                    Link("Privacy policy", destination: Self.privacy).frame(minHeight: 44)
                }
                .font(.footnote)
                .foregroundStyle(Color(.muted))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(isBusy)
            .overlay { if isBusy { ProgressView().controlSize(.large) } }
            .navigationTitle(Text(verbatim: "LocalFlow"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close).disabled(isBusy) } }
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
                    .background(Color(.buttonFill), in: .rect(cornerRadius: 12))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

enum PlanText {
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
