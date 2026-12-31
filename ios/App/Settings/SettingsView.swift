import SwiftUI

struct SettingsContent: View {
    let pcName: String
    let phoneName: String
    let isOnline: Bool?
    let disconnect: () -> Void
    @State private var asksToDisconnect = false
    @AppStorage(SendModel.mostCompatibleKey) private var isMostCompatible = false

    var body: some View {
        Page {
            Card("Computer") {
                Beside {
                    Avatar(systemImage: "laptopcomputer")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: pcName).font(.headline).foregroundStyle(Color(.ink)).lineLimit(1).minimumScaleFactor(0.4)
                        if let isOnline {
                            Label { Text(isOnline ? "Connected" : "Not reachable") } icon: { Image(systemName: isOnline ? "checkmark.circle.fill" : "wifi.exclamationmark").foregroundStyle(isOnline ? Color(.good) : Color(.warnInk)) }
                                .font(.footnote).foregroundStyle(Color(.muted))
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                Divider().overlay(Color(.line))
                Beside {
                    Text("Name of this iPhone").foregroundStyle(Color(.ink)).frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: phoneName).foregroundStyle(Color(.muted))
                }
                .accessibilityElement(children: .combine)
                SecondaryButton("Disconnect", systemImage: "xmark.circle", role: .destructive) { asksToDisconnect = true }
                    .confirmationDialog("To connect again you need the code from the computer.", isPresented: $asksToDisconnect, titleVisibility: .visible) {
                        Button("Disconnect", role: .destructive, action: disconnect)
                    }
            }
            Card("Photos and videos") {
                Toggle("Most compatible format", isOn: $isMostCompatible).tint(Color(.buttonFill)).foregroundStyle(Color(.ink))
                Text("For photos you choose one by one. On: they are sent as JPEG and H.264, which takes longer to prepare, and without the video of a Live Photo or the original of an edited photo. Off: as they are stored; some Windows PCs need an add-on to open HEIC photos and HEVC videos. Sending all photos at once always sends them as they are stored.")
                    .font(.footnote).foregroundStyle(Color(.muted))
            }
            Card("Connection and security") {
                Note("Files travel only inside your local network and are never uploaded anywhere. They are not encrypted, so use a network you trust, such as your home Wi-Fi or your own hotspot.")
            }
            Card("About") {
                BrandName()
                Text("Your files. Your devices. No internet.").font(.subheadline).foregroundStyle(Color(.muted))
                Text("Version \(Self.info("CFBundleShortVersionString")) (\(Self.info("CFBundleVersion")))").font(.footnote).foregroundStyle(Color(.muted))
                NavigationLink { LabView() } label: { Text(verbatim: "اختبارات (مؤقتة)").frame(minHeight: 44) }
            }
        }
        .navigationTitle("Settings")
    }

    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
}
