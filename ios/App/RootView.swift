import SwiftUI

struct RootView: View {
    @State private var app = AppModel()

    var body: some View {
        if app.pairing == nil {
            ConnectView()
                .environment(app)
        } else if app.showsAcceptHint {
            AcceptHintView { app.showsAcceptHint = false }
        } else {
            ConnectedView()
                .environment(app)
        }
    }
}

/// Stands in for the Send and Receive tabs until they exist.
private struct ConnectedView: View {
    @Environment(AppModel.self) private var app
    @State private var asksToDisconnect = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Connected to \(app.pairing?.pcName ?? "")")
                }
                Section {
                    NavigationLink { LabView() } label: { Text(verbatim: "اختبارات (مؤقتة)") }
                }
                Section {
                    Button("Disconnect", role: .destructive) { asksToDisconnect = true }
                        .confirmationDialog("To connect again you need the code from the computer.", isPresented: $asksToDisconnect, titleVisibility: .visible) {
                            Button("Disconnect", role: .destructive) { app.disconnect() }
                        }
                } footer: {
                    Text("Version \(Self.info("CFBundleShortVersionString")) (\(Self.info("CFBundleVersion")))")
                }
            }
            .navigationTitle(Text(verbatim: "LocalFlow"))
        }
    }

    private static func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }
}
