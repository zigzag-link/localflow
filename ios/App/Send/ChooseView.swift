import LocalFlowCore
import SwiftUI

/// What to send: everything, everything new, or a choice.
struct ChooseView: View {
    let record: SentRecord
    var send: ([SendItem]) -> Void
    var choose: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var state = State.looking(0)

    enum State { case looking(Int), ready(PhotoLibrary.Scan), refused }

    var body: some View {
        NavigationStack {
            ChooseList(state: state, send: { send($0); dismiss() }, choose: { dismiss(); choose() },
                       openSettings: { openURL(URL(string: UIApplication.openSettingsURLString)!) })
                .navigationTitle("Send photos")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task {
            guard await PhotoLibrary.askForAccess() else { state = .refused; return }
            state = .ready(await PhotoLibrary.scan(record: record) { n in Task { @MainActor in if case .looking = state { state = .looking(n) } } })
        }
    }
}

struct ChooseList: View {
    let state: ChooseView.State
    var send: ([SendItem]) -> Void = { _ in }
    var choose: () -> Void = {}
    var openSettings: () -> Void = {}

    var body: some View {
        List {
            switch state {
            case .looking(let n):
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Looking through your photos… \(n)").monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            case .ready(let scan):
                Section {
                    row("Not sent yet", scan.photosNotSent, scan.notSent)
                    row("All photos and videos", scan.photos, scan.all)
                } footer: {
                    Text("Live Photos go with their video, and edited photos with the original. Nothing is deleted from this iPhone.")
                }
            case .refused:
                Section {
                    Text("To send all photos at once, LocalFlow needs access to your photos.")
                    Button("Open Settings", action: openSettings)
                }
            }
            Section {
                Button("Choose photos", systemImage: "photo.on.rectangle", action: choose)
            }
        }
    }

    private func row(_ title: LocalizedStringKey, _ photos: Int, _ items: [SendItem]) -> some View {
        Button { send(items) } label: {
            LabeledContent {
                VStack(alignment: .trailing) {
                    Text(photos, format: .number).monospacedDigit()
                    if let size = Self.size(items) { Text(size, format: .byteCount(style: .file)).font(.footnote) }
                }
            } label: { Text(title) }
        }
        .disabled(items.isEmpty)
    }

    /// Only when every size is known: half a sum would mislead.
    static func size(_ items: [SendItem]) -> Int64? {
        var sum: Int64 = 0
        for item in items { guard let size = item.size else { return nil }; sum += size }
        return items.isEmpty ? nil : sum
    }
}
