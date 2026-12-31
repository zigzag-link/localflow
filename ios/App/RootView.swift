import SwiftUI

struct RootView: View {
    var body: some View {
        VStack(spacing: 8) {
            Text(verbatim: "LocalFlow").font(.largeTitle.bold())
            Text("Version \(Self.info("CFBundleShortVersionString")) (\(Self.info("CFBundleVersion")))")
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding()
    }

    private static func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
    }
}
