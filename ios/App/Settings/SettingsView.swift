import LocalFlowCore
import SwiftUI

enum WebPage {
    static let help = URL(string: "https://github.com/zigzag-link/localflow/issues")!
    static let privacy = URL(string: "https://github.com/zigzag-link/localflow/blob/master/PRIVACY.md")!
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

struct SettingsContent: View {
    let pcName: String
    let phoneName: String
    let isOnline: Bool?
    var newer: StoreVersion?
    var updates = Updates.State.notAsked
    var checkForUpdate: () -> Void = {}
    let disconnect: () -> Void
    @State private var asksToDisconnect = false
    @AppStorage(SendModel.mostCompatibleKey) private var isMostCompatible = false
    @AppStorage(SendModel.byMonthKey) private var isByMonth = false
    @State private var language = AppLanguage.chosen
    @AppStorage(Look.key) private var look = Look.wine
    @AppStorage(Appearance.key) private var appearance = Appearance.system
    @Environment(\.dynamicTypeSize) private var typeSize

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
            Card("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 200 : 84), spacing: 8)], spacing: 14) {
                    ForEach(Look.allCases, content: swatch)
                }
            }
            Card("Language") {
                Picker("Language", selection: Binding(get: { language }, set: { AppLanguage.chosen = $0; language = $0 })) { // written first: the note below reads it
                    Text("Language of this iPhone").tag("")
                    ForEach(AppLanguage.all, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(minHeight: 44)
                if AppLanguage.waitsForStart { Note("To see the new language, close LocalFlow in the app switcher and open it again.") }
            }
            Card("Photos and videos") {
                Toggle("A folder for each month", isOn: $isByMonth).tint(look.color(.fill)).foregroundStyle(Color(.ink))
                Text("On the computer, photos go into folders such as 2026/12, by the day they were taken. Photos you choose by hand go there only if LocalFlow may see your library. Photos shared from another app or chosen under Files do not.").font(.footnote).foregroundStyle(Color(.muted))
                Divider().overlay(Color(.line))
                Toggle("Most compatible format", isOn: $isMostCompatible).tint(look.color(.fill)).foregroundStyle(Color(.ink))
                Text("For photos you choose by hand. On: they are sent as JPEG and H.264, which takes longer to prepare, and without the video of a Live Photo or the original of an edited photo. Off: as they are stored; some Windows PCs need an add-on to open HEIC photos and HEVC videos. The other ways always send them as they are stored.")
                    .font(.footnote).foregroundStyle(Color(.muted))
            }
            Card("Connection and security") {
                Note("Files travel only inside your local network and are never uploaded anywhere. They are not encrypted, so use a network you trust, such as your home Wi-Fi or your own hotspot.")
            }
            Card("About") {
                BrandName()
                Text("Your files. Your devices. Your network.").font(.subheadline).foregroundStyle(Color(.muted))
                Text("Version \(Self.info("CFBundleShortVersionString")) (\(Self.info("CFBundleVersion")))").font(.footnote).foregroundStyle(Color(.muted))
                if let newer { UpdateRow(version: newer) } else {
                    SecondaryButton("Check for an update", systemImage: "arrow.triangle.2.circlepath", action: checkForUpdate).disabled(updates == .asking)
                    switch updates {
                    case .notAsked: EmptyView()
                    case .asking: ProgressView()
                    case .newest: Label("You have the newest version.", systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(Color(.muted))
                    case .noAnswer: Note("The App Store could not be reached. Check the internet connection.", .warning)
                    }
                }
                Text("LocalFlow asks the App Store once a day whether there is a newer version. Your files stay in your own network.").font(.footnote).foregroundStyle(Color(.muted))
                VStack(alignment: .leading, spacing: 0) {
                    Link("Help and contact", destination: WebPage.help).frame(minHeight: 44)
                    Link("Privacy policy", destination: WebPage.privacy).frame(minHeight: 44)
                }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic) // a large title does not wrap
    }

    private func swatch(_ color: Look) -> some View {
        Button { look = color } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(LinearGradient(colors: [color.color(.main), color.color(.bright)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                    .overlay { if color == look { Image(systemName: "checkmark").font(.headline).foregroundStyle(.white) } }
                    .padding(4)
                    .overlay { Circle().strokeBorder(color == look ? Color(.ink) : .clear, lineWidth: 2) }
                Text(color.name).font(.footnote.weight(color == look ? .semibold : .regular)).foregroundStyle(Color(.ink))
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(color == look ? .isSelected : [])
    }

    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
}
