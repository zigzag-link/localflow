import LocalFlowCore
import SwiftUI
import UniformTypeIdentifiers

/// LocalFlow in the share sheet. It only keeps a copy: iOS gives it little memory and ends it at any moment, so the app
/// does the sending.
@objc(ShareController) final class ShareController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        isModalInPresentation = true // Cancel and Done both say what happens to the files
        let items = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }.filter { !Copying.isLink($0) }
        let copying = Copying(items)
        let host = UIHostingController(rootView: ShareView(copying: copying, close: { [weak self] in
            copying.stop()
            self?.extensionContext?.completeRequest(returningItems: nil)
        }))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        copying.start()
    }
}

/// Copies what was shared, one after the other. The app sees all of it at the end, or nothing after a cancel.
@MainActor @Observable final class Copying {
    let total: Int
    private(set) var copied = 0
    private(set) var failed = 0
    private(set) var isDone = false
    let isPaired = PairingStore(folder: SharedPaths.container).load() != nil
    private let items: [NSItemProvider]
    private var work: Task<Void, Never>?
    private let inbox = SharedInbox(folder: SharedPaths.inbox)
    private var ids: [String] = []

    init(_ items: [NSItemProvider]) { self.items = items; total = items.count }

    func start() {
        work = Task {
            for (i, item) in items.enumerated() {
                do { ids.append(try await Self.copy(item, number: i, to: inbox)); copied += 1 } catch { failed += 1 }
                if Task.isCancelled { return discard() }
            }
            inbox.show(ids)
            isDone = true
        }
    }

    /// iOS may end the sheet at once, so what is there goes first. A file that is still loading goes after it.
    func stop() {
        guard !isDone else { return }
        work?.cancel()
        discard()
    }

    private func discard() {
        ids.forEach(inbox.discard)
        ids = []
    }

    private struct NoFile: Error {}

    /// The address of a page, which Safari gives along with a PDF.
    static func isLink(_ item: NSItemProvider) -> Bool {
        let types = item.registeredTypeIdentifiers.compactMap { UTType($0) }
        return !types.isEmpty && types.allSatisfy { $0.conforms(to: .url) && !$0.conforms(to: .fileURL) }
    }

    private static func copy(_ item: NSItemProvider, number: Int, to inbox: SharedInbox) async throws -> String {
        let types = item.registeredTypeIdentifiers.compactMap { UTType($0) }, suggested = item.suggestedName
        // A Live Photo offers a bundle first; its still image comes after.
        if let type = types.first(where: { $0.conforms(to: .image) || $0.conforms(to: .movie) }) ?? types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) }) {
            return try await withCheckedThrowingContinuation { done in
                _ = item.loadFileRepresentation(forTypeIdentifier: type.identifier) { @Sendable url, error in
                    done.resume(with: Result {
                        guard let url else { throw error ?? NoFile() }
                        return try inbox.add(url, name: Names.fileName(suggested: suggested ?? url.lastPathComponent, loaded: url, index: number), isTemporary: true) // gone as soon as this returns
                    })
                }
            }
        }
        // a folder
        return try await withCheckedThrowingContinuation { (done: CheckedContinuation<String, any Error>) in
            _ = item.loadObject(ofClass: URL.self) { @Sendable url, error in
                done.resume(with: Result {
                    guard let url, url.isFileURL else { throw error ?? NoFile() }
                    let isOpen = url.startAccessingSecurityScopedResource()
                    defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
                    return try inbox.add(url, name: url.lastPathComponent, isTemporary: false)
                })
            }
        }
    }
}

struct ShareView: View {
    let copying: Copying
    let close: () -> Void

    /// That of the app, with the numbers of this phone's region. Read each time: iOS keeps this process for the next share.
    @State private var language: Locale = {
        let code = (try? String(contentsOf: SharedPaths.language, encoding: .utf8)) ?? Bundle.main.preferredLocalizations.first ?? "en"
        var parts = Locale.Components(locale: .current)
        parts.languageComponents.languageCode = Locale.LanguageCode(code)
        parts.languageComponents.script = nil
        return Locale(components: parts)
    }()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if copying.isDone {
                    Image(systemName: copying.copied > 0 ? "checkmark.circle.fill" : "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
                    if copying.copied > 0 {
                        Text("\(copying.copied) files are ready").font(.title3.bold())
                        Text(copying.isPaired ? "Open LocalFlow to start sending to the computer." : "Open LocalFlow and connect it to your computer. Sending starts then.").foregroundStyle(.secondary)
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
        .environment(\.locale, language)
        .environment(\.layoutDirection, language.language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight)
        .tint(Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.86, green: 0.63, blue: 0.69, alpha: 1) : UIColor(red: 0.55, green: 0.19, blue: 0.29, alpha: 1) })) // the app's own wine red
    }
}
