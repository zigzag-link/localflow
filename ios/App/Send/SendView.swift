import LocalFlowCore
import SwiftUI

struct SendScreen: View {
    let model: SendModel
    let pcName: String
    @State private var isPicking = false
    @State private var preselected: [String] = []
    @AppStorage(SendModel.mostCompatibleKey) private var isMostCompatible = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HomeContent(progress: model.progress, photos: model.photos, isOnline: model.isOnline, failed: model.failed, current: model.current, lastSent: model.lastSent, pcName: pcName,
                    actions: .init(send: model.send, choose: { preselected = []; isPicking = true }, chooseAgain: { preselected = model.toReselect; isPicking = true },
                                   allowPhotos: { Task { await model.lookAtPhotos(asks: true) } }, openSettings: { openURL(URL(string: UIApplication.openSettingsURLString)!) },
                                   stop: model.stop, resume: model.resume, retry: model.retry, close: model.close))
            .sheet(isPresented: $isPicking) {
                PhotoPicker(preselected: preselected, isMostCompatible: isMostCompatible) { results in
                    isPicking = false
                    model.pickedPhotos(results)
                }
                .ignoresSafeArea()
            }
            .sensoryFeedback(trigger: model.progress.phase) { _, new in
                switch new {
                case .finished: .success
                case .stopped(.declined), .stopped(.noAnswer), .stopped(.noSpace), .stopped(.unreachable): .warning
                default: nil
                }
            }
            .task(id: phase) {
                guard phase == .active else { return }
                await model.lookAtPhotos(asks: false)
                await model.watchTheComputer()
            }
    }
}

/// What the app knows of the photos on this phone.
enum PhotoCounts { case notAsked, refused, looking(Int), known(PhotoLibrary.Scan) }

struct HomeContent: View {
    struct Actions {
        var send: ([SendItem]) -> Void = { _ in }
        var choose: () -> Void = {}
        var chooseAgain: () -> Void = {}
        var allowPhotos: () -> Void = {}
        var openSettings: () -> Void = {}
        var stop: () -> Void = {}
        var resume: () -> Void = {}
        var retry: () -> Void = {}
        var close: () -> Void = {}
    }

    let progress: SendProgress
    let photos: PhotoCounts
    /// nil until the computer was asked for the first time.
    var isOnline: Bool?
    var failed: [SendItem] = []
    var current: [SendItem] = []
    var lastSent: LastSent?
    let pcName: String
    var actions = Actions()

    var body: some View {
        List {
            Section { ComputerCard(name: pcName, isOnline: isOnline, lastSent: lastSent, progress: progress, stop: isActive ? actions.stop : nil) }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            if progress.phase == .idle { choices } else { sending }
        }
        .navigationTitle(Text(verbatim: "LocalFlow"))
        .safeAreaInset(edge: .bottom) {
            if let button = mainButton {
                PrimaryButton(button.title, action: button.action).padding().background(.bar)
            }
        }
    }

    private var isActive: Bool {
        switch progress.phase {
        case .preparing, .waitingForApproval, .sending, .reconnecting: true
        default: false
        }
    }

    private var mainButton: (title: LocalizedStringKey, action: () -> Void)? {
        switch progress.phase {
        case .idle:
            switch photos {
            case .known(let scan) where !scan.notSent.isEmpty: ("Send \(scan.photosNotSent) photos and videos", { actions.send(scan.notSent) })
            case .known, .refused: ("Choose photos", actions.choose)
            case .notAsked: ("Send my photos", actions.allowPhotos)
            case .looking: nil
            }
        case .stopped(let reason) where hasRest: (SendText.goOn(reason), actions.resume)
        case .stopped, .finished: ("Done", actions.close)
        default: nil
        }
    }

    private var hasRest: Bool { progress.sent + progress.failed + progress.needsReselect < progress.total }

    // MARK: - nothing is being sent

    @ViewBuilder private var choices: some View {
        switch photos {
        case .notAsked:
            Section {
                Text("Send every photo and video on this iPhone at once. LocalFlow reads them from your library, so it asks for access first.")
                Button("Choose photos", systemImage: "photo.on.rectangle", action: actions.choose)
            }
        case .refused:
            Section {
                Text("To send all photos at once, LocalFlow needs access to your photos.")
                Button("Open Settings", systemImage: "gearshape", action: actions.openSettings)
            }
        case .looking(let n):
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking through your photos… \(n)").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        case .known(let scan):
            Section {
                if scan.notSent.isEmpty {
                    Label("Everything on this iPhone was sent", systemImage: "checkmark.circle")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Not sent yet").foregroundStyle(.secondary)
                        Text(scan.photosNotSent, format: .number).font(.largeTitle.bold()).monospacedDigit()
                        if let size = Self.size(scan.notSent) { Text(size, format: .byteCount(style: .file)).foregroundStyle(.secondary) }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Photos and videos").textCase(nil)
            } footer: {
                Text("Live Photos go with their video, and edited photos with the original. Nothing is deleted from this iPhone.")
            }
            Section {
                Button("Choose photos", systemImage: "photo.on.rectangle", action: actions.choose)
                Button { actions.send(scan.all) } label: {
                    LabeledContent {
                        Text(scan.photos, format: .number).monospacedDigit()
                    } label: { Label("Send all again", systemImage: "arrow.triangle.2.circlepath") }
                }
                .disabled(scan.all.isEmpty)
            }
        }
    }

    /// Only when every size is known: half a sum would mislead.
    static func size(_ items: [SendItem]) -> Int64? {
        var sum: Int64 = 0
        for item in items { guard let size = item.size else { return nil }; sum += size }
        return items.isEmpty ? nil : sum
    }

    // MARK: - a send

    @ViewBuilder private var sending: some View {
        if let detail = SendText.detail(progress, pc: pcName) {
            Section { Text(detail).fixedSize(horizontal: false, vertical: true) }
        }
        if progress.needsReselect > 0 {
            Section {
                Text("\(progress.needsReselect) photos were not ready when LocalFlow closed.")
                Button("Choose them again", action: actions.chooseAgain)
            }
        }
        if !failed.isEmpty {
            Section {
                ForEach(failed) { item in
                    VStack(alignment: .leading) {
                        Text(verbatim: item.name ?? "–").lineLimit(1).truncationMode(.middle)
                        Text("Could not be opened or sent").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button("Try again", action: actions.retry)
            } header: {
                Text("Not sent (\(progress.failed))").textCase(nil)
            }
        }
        if !current.isEmpty {
            Section {
                ForEach(current) { item in
                    HStack {
                        Text(verbatim: item.name ?? "–").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if let size = item.size { Text(size, format: .byteCount(style: .file)).foregroundStyle(.secondary).monospacedDigit() }
                    }
                }
            } header: {
                Text("Now").textCase(nil)
            }
        }
    }
}

/// The computer at the other end, and during a send how far it is.
private struct ComputerCard: View {
    let name: String
    let isOnline: Bool?
    let lastSent: LastSent?
    let progress: SendProgress
    let stop: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Label { Text(verbatim: name).lineLimit(2) } icon: { Image(systemName: "laptopcomputer") }.font(.headline)
                Spacer(minLength: 12)
                if let isOnline { Label(isOnline ? "Connected" : "Not reachable", systemImage: isOnline ? "checkmark.circle.fill" : "wifi.exclamationmark").font(.subheadline) }
            }
            if progress.phase == .idle {
                if let lastSent {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Last sent").font(.subheadline).opacity(0.8)
                        HStack(spacing: 6) {
                            Text("\(lastSent.count) files")
                            Text(lastSent.date, format: .relative(presentation: .named)).opacity(0.8)
                        }
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Text("Ready to receive your photos").font(.title3.bold())
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(SendText.headline(progress)).font(.title.bold()).monospacedDigit().contentTransition(.numericText()).fixedSize(horizontal: false, vertical: true)
                    if let total = progress.bytesTotal, total > 0 {
                        ProgressView(value: Double(min(progress.bytesSent, total)), total: Double(total)).tint(.white)
                    } else {
                        ProgressView(value: Double(progress.sent), total: Double(max(progress.total, 1))).tint(.white)
                    }
                    if let bytes = SendText.bytes(progress) { Text(verbatim: bytes).font(.subheadline).monospacedDigit() }
                }
                .accessibilityElement(children: .combine)
                if let stop {
                    Button("Stop", systemImage: "stop.fill", action: stop).buttonStyle(.bordered).tint(.white)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topLeading) {
                Color(red: 0.4, green: 0.125, blue: 0.196)
                Arrows().stroke(.white.opacity(0.06), style: StrokeStyle(lineWidth: 20, lineCap: .round, lineJoin: .round)).frame(width: 190, height: 190).offset(x: -30, y: -20)
            }
        }
        .clipShape(.rect(cornerRadius: 24))
    }
}
