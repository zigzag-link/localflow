import LocalFlowCore
import SwiftUI

struct CodeEntryView: View {
    let address: PCAddress
    /// The code out of the QR: there is nothing to type then.
    let scanned: String?

    @Environment(AppModel.self) private var app
    @State private var code = ""
    @State private var phoneName = UIDevice.current.name
    @State private var isWaiting = false
    @State private var problem: LocalizedStringKey?
    @State private var attempt: Task<Void, Never>?

    var body: some View {
        Form {
            if isWaiting {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Approve the connection on the computer.")
                    }
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(Color(.surface))
            } else {
                Section {
                    TextField("Pairing code", text: $code, prompt: Text(verbatim: "000000"))
                        .keyboardType(.numberPad)
                        .font(.title2.monospacedDigit())
                        .environment(\.layoutDirection, .leftToRight)
                } footer: {
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Color(.badInk))
                    } else {
                        Text("The 6 digits LocalFlow shows on the computer.")
                    }
                }
                .listRowBackground(Color(.surface))
                Section("Name of this iPhone") {
                    TextField("Name of this iPhone", text: $phoneName)
                }
                .listRowBackground(Color(.surface))
            }
        }
        .onBrandGround()
        .navigationTitle("Pairing code")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !isWaiting {
                PrimaryButton("Connect") { connect(with: PairingFlow.code(typed: code)) }
                    .disabled(PairingFlow.code(typed: code) == nil)
                    .padding()
            }
        }
        .onChange(of: code) { if !code.isEmpty { problem = nil } }
        .onAppear { if let scanned, attempt == nil { connect(with: scanned) } }
        .onDisappear { attempt?.cancel() }
    }

    private func connect(with code: String?) {
        guard let code else { return }
        let name = phoneName.trimmingCharacters(in: .whitespaces)
        let address = address
        isWaiting = true
        problem = nil
        attempt = Task {
            let back: (pairing: Pairing, token: String)?
            do {
                back = try await KnownPC.comeBack(to: address, known: Keychain.known()) { PCClient(address: address, token: $0, transport: URLSessionTransport()) }
            } catch {
                guard !Task.isCancelled else { return }
                isWaiting = false
                return show(Self.text(for: .unreachable))
            }
            guard !Task.isCancelled else { return }
            if let back {
                isWaiting = false
                do { try app.save(back.pairing, token: back.token, isNew: false) } catch { show("The iPhone could not save the connection. Try again.") }
                return
            }
            let client = PCClient(address: address, token: nil, transport: URLSessionTransport())
            let result = await PairingFlow(link: client).run(code: code, phoneName: name.isEmpty ? "iPhone" : name)
            guard !Task.isCancelled else { return }
            isWaiting = false
            switch result {
            case .paired(let token, let deviceID, let pcName, let pcID):
                do {
                    try app.save(Pairing(pcID: pcID, pcName: pcName, deviceID: deviceID, phoneName: name, address: address), token: token)
                } catch { show("The iPhone could not save the connection. Try again.") }
            case .failed(let failure): show(Self.text(for: failure))
            }
        }
    }

    private func show(_ text: LocalizedStringKey) {
        problem = text
        code = ""
    }

    static func text(for failure: PairingFailure) -> LocalizedStringKey {
        switch failure {
        case .wrongCode: "Wrong or expired code. Look at the computer for the current one."
        case .tooManyAttempts: "Too many attempts. Wait a minute."
        case .declined: "The computer declined the connection."
        case .expired: "No answer from the computer. Try again."
        case .unreachable: "Cannot reach the computer. Check that both are on the same Wi-Fi, LocalFlow is open on the PC, and Local Network is on for LocalFlow in the iPhone's Settings."
        }
    }
}

/// Shown once after pairing: the app cannot change this setting on the PC by itself.
struct AcceptHintView: View {
    var done: () -> Void

    var body: some View {
        NavigationStack {
            Page {
                Hero {
                    Image(systemName: "checkmark.circle").font(.largeTitle).accessibilityHidden(true)
                    Text("Connected").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text("The computer asks before it takes files from this iPhone.").foregroundStyle(.white.opacity(0.85))
                }
                Card("To be asked less") {
                    Text("On the computer, open Settings in LocalFlow and turn on:").foregroundStyle(Color(.muted))
                    Note("Accept files automatically from trusted devices")
                }
                PrimaryButton("Continue", action: done)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .principal) { BrandName() } }
        }
    }
}
