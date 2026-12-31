import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var asksToDisconnect = false
    @AppStorage(SendModel.mostCompatibleKey) private var isMostCompatible = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Computer", value: app.pairing?.pcName ?? "")
                    LabeledContent("Name of this iPhone", value: app.pairing?.phoneName ?? "")
                    Button("Disconnect", role: .destructive) { asksToDisconnect = true }
                        .confirmationDialog("To connect again you need the code from the computer.", isPresented: $asksToDisconnect, titleVisibility: .visible) {
                            Button("Disconnect", role: .destructive) { app.disconnect() }
                        }
                }
                Section {
                    Toggle("Most compatible format", isOn: $isMostCompatible)
                } header: {
                    Text("Photos and videos")
                } footer: {
                    Text("Off: sent as they are stored. Some Windows PCs need an add-on to open HEIC photos and HEVC videos. On: sent as JPEG and H.264, which takes longer to prepare. This works for chosen photos when LocalFlow has no access to all of them.")
                }
                Section {
                    NavigationLink { LabView() } label: { Text(verbatim: "اختبارات (مؤقتة)") }
                } footer: {
                    Text("Version \(Self.info("CFBundleShortVersionString")) (\(Self.info("CFBundleVersion")))")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
}
