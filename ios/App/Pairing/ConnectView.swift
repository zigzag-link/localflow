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

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Text("On your Windows PC, open LocalFlow. Both must be on the same Wi-Fi.")
                }
                Section {
                    NavigationLink("Enter the address", value: Step.address)
                }
                Section {
                    ShareLink("Get LocalFlow for Windows", item: Self.pcApp)
                } footer: {
                    Text("Open this link on your PC.")
                }
            }
            .navigationTitle("Connect to your computer")
            .safeAreaInset(edge: .bottom) {
                PrimaryButton("Scan the QR code", systemImage: "qrcode.viewfinder") { isScanning = true }
                    .padding()
                    .background(.bar)
            }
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
                        .foregroundStyle(.red)
                } else {
                    Text("LocalFlow on the computer shows it next to the QR code.")
                }
            }
        }
        .navigationTitle("Enter the address")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Next", action: next).disabled(text.isEmpty) }
        .onChange(of: text) { isWrong = false }
    }

    private func next() {
        if let address = PCAddress(typed: text) { done(address) } else { isWrong = true }
    }
}

struct PrimaryButton: View {
    private let title: LocalizedStringKey
    private let systemImage: String?
    private let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
            }
            .font(.headline)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(Color(.buttonFill))
    }
}
