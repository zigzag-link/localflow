import LocalFlowCore
import SwiftUI
import UniformTypeIdentifiers

/// LocalFlow in the share sheet. It only keeps a copy: iOS gives it little memory and ends it at any moment, so the app
/// does the sending.
@objc(ShareController) final class ShareController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        let copying = Copying(items)
        let host = UIHostingController(rootView: ShareView(copying: copying) { [weak self] in
            copying.stop()
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        copying.start()
    }
}

/// Copies what was shared, one after the other.
@MainActor @Observable final class Copying {
    let total: Int
    private(set) var copied = 0
    private(set) var failed = 0
    var isDone: Bool { copied + failed == total }
    let isPaired = PairingStore(folder: SharedPaths.container).load() != nil
    private let items: [NSItemProvider]
    private var work: Task<Void, Never>?

    init(_ items: [NSItemProvider]) { self.items = items; total = items.count }

    func start() {
        work = Task {
            let inbox = SharedInbox(folder: SharedPaths.inbox)
            for (i, item) in items.enumerated() {
                do { try await Self.copy(item, number: i, to: inbox); copied += 1 } catch { failed += 1 }
                if Task.isCancelled { return }
            }
        }
    }

    func stop() { work?.cancel() }

    private struct NoFile: Error {}

    private static func copy(_ item: NSItemProvider, number: Int, to inbox: SharedInbox) async throws {
        let types = item.registeredTypeIdentifiers.compactMap { UTType($0) }, suggested = item.suggestedName
        // A Live Photo offers a bundle first; its still image comes after.
        if let type = types.first(where: { $0.conforms(to: .image) || $0.conforms(to: .movie) }) ?? types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) }) {
            return try await withCheckedThrowingContinuation { done in
                _ = item.loadFileRepresentation(forTypeIdentifier: type.identifier) { @Sendable url, error in
                    done.resume(with: Result {
                        guard let url else { throw error ?? NoFile() }
                        try inbox.add(url, name: Names.fileName(suggested: suggested, loaded: url, index: number), isTemporary: true) // gone as soon as this returns
                    })
                }
            }
        }
        // a folder
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            _ = item.loadObject(ofClass: URL.self) { @Sendable url, error in
                done.resume(with: Result {
                    guard let url, url.isFileURL else { throw error ?? NoFile() }
                    let isOpen = url.startAccessingSecurityScopedResource()
                    defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                    try inbox.add(url, name: url.lastPathComponent, isTemporary: false)
                })
            }
        }
    }
}

struct ShareView: View {
    let copying: Copying
    let close: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if copying.isDone {
                    Image(systemName: copying.copied > 0 ? "checkmark.circle.fill" : "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
                    if copying.copied > 0 {
                        Text("\(copying.copied) files are ready").font(.title3.bold())
                        Text(copying.isPaired ? "Open LocalFlow to send them to the computer." : "Open LocalFlow and connect it to your computer. Then they are sent.").foregroundStyle(.secondary)
                    }
                    if copying.failed > 0 { Text("\(copying.failed) files could not be read.").foregroundStyle(.secondary) }
                } else {
                    ProgressView(value: Double(copying.copied + copying.failed), total: Double(max(copying.total, 1)))
                    Text("Getting the files ready").font(.headline)
                }
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(Text(verbatim: "LocalFlow"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if copying.isDone {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: close) }
                } else {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
                }
            }
        }
        .tint(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.86, green: 0.63, blue: 0.69, alpha: 1) : UIColor(red: 0.55, green: 0.19, blue: 0.29, alpha: 1) })) // the app's own wine red
    }
}
