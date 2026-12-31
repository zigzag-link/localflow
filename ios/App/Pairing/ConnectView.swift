import LocalFlowCore
import SwiftUI

struct ConnectView: View {
    enum Step: Hashable {
        case address
        case code(PCAddress, scanned: String?)
    }

    /// The Microsoft Store page of the PC app.
    static let pcApp = URL(string: "https://apps.microsoft.com/detail/9MV8ZTPVMM2L")!

    @State private var path: [Step] = []
    @State private var isScanning = false
    @State private var showsPlans = false
    @Environment(AppModel.self) private var app

    private var left: Int { app.shop.free.left }

    var body: some View {
        NavigationStack(path: $path) {
            Page {
                Hero {
                    Image(systemName: "laptopcomputer.and.iphone").font(.largeTitle).accessibilityHidden(true)
                    Text("Connect to your computer").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("On your Windows PC, open LocalFlow. Both must be on the same Wi-Fi.").foregroundStyle(.white.opacity(0.85))
                    HeroButton("Scan the QR code", systemImage: "qrcode.viewfinder") { isScanning = true }.padding(.top, 6)
                }
                .fixedSize(horizontal: false, vertical: true)
                Card("No QR code?") {
                    Text("LocalFlow on the computer shows an address next to it.").font(.subheadline).foregroundStyle(Color(.muted))
                    SecondaryButton("Enter the address", systemImage: "keyboard") { path.append(.address) }
                }
                Card("LocalFlow is not on the computer yet?") {
                    Text("Open this link on your PC.").font(.subheadline).foregroundStyle(Color(.muted))
                    ShareLink(item: Self.pcApp) { Label("Get LocalFlow for Windows", systemImage: "square.and.arrow.up").font(.headline).frame(minHeight: 44).contentShape(.rect) }
                }
                // who paid before must not need a computer to get it back
                Card("Subscription") {
                    Group {
                        if app.shop.isPaid { Text("Send as many photos and videos as you like.") }
                        else if left == app.shop.free.limit { Text("The first \(left) photos and videos are free. After that you choose a plan.") }
                        else if left > 0 { Text("\(left) free photos left") }
                        else { Text("The free photos are used up") }
                    }
                    .font(.subheadline).foregroundStyle(Color(.muted))
                    SecondaryButton("Plans and purchases", systemImage: "infinity") { showsPlans = true }
                }
                .sheet(isPresented: $showsPlans) { PaywallSheet(shop: app.shop) }
            }
            .navigationTitle("Connect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { BrandName() } }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .address: AddressView { path.append(.code($0, scanned: nil)) }
                case .code(let address, let scanned): CodeEntryView(address: address, scanned: scanned)
                }
            }
            .sheet(isPresented: $isScanning) {
                QRScannerView { link in
                    isScanning = false
                    path = [.code(link.address, scanned: link.code)]
                }
            }
        }
    }
}

private struct AddressView: View {
    var done: (PCAddress) -> Void
    @State private var text = ""
    @State private var isWrong = false

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $text, prompt: Text(verbatim: "192.168.1.5"))
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .environment(\.layoutDirection, .leftToRight)
                    .onSubmit(next)
            } footer: {
                if isWrong {
                    Label("This is not an address on your Wi-Fi. It looks like 192.168.1.5.", systemImage: "exclamationmark.circle")
                        .foregroundStyle(Color(.badInk))
                } else {
                    Text("LocalFlow on the computer shows it next to the QR code.")
                }
            }
            .listRowBackground(Color(.surface))
        }
        .onBrandGround()
        .navigationTitle("Enter the address")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Next", action: next).disabled(text.isEmpty) }
        .onChange(of: text) { isWrong = false }
    }

    private func next() {
        if let address = PCAddress(typed: text) { done(address) } else { isWrong = true }
    }
}
