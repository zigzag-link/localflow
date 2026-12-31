import LocalFlowCore
import SwiftUI

struct SendScreen: View {
    let model: SendModel
    let pcName: String
    let showTransfers: () -> Void
    @State private var isPicking = false
    @State private var preselected: [String] = []
    @AppStorage(SendModel.mostCompatibleKey) private var isMostCompatible = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        HomeContent(progress: model.progress, photos: model.photos, isOnline: model.isOnline, failed: model.failed, current: model.current, history: model.history.sends, pcName: pcName,
                    speed: model.speed, secondsLeft: model.secondsLeft, isMostCompatible: isMostCompatible,
                    actions: .init(send: model.send, choose: { preselected = []; isPicking = true }, chooseAgain: { preselected = model.toReselect; isPicking = true },
                                   allowPhotos: { Task { await model.lookAtPhotos(asks: true) } }, openSettings: { openURL(URL(string: UIApplication.openSettingsURLString)!) },
                                   stop: model.stop, resume: model.resume, retry: model.retry, close: model.close, cancel: model.cancelSend, showTransfers: showTransfers))
            .sheet(isPresented: $isPicking) { [preselected] in // read here, or the first picker opens with the old choice
                PhotoPicker(preselected: preselected, isMostCompatible: isMostCompatible) { results in
                    isPicking = false
                    model.pickedPhotos(results)
                }
                .ignoresSafeArea()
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
        var cancel: () -> Void = {}
        var showTransfers: () -> Void = {}
    }

    let progress: SendProgress
    let photos: PhotoCounts
    /// nil until the computer was asked for the first time.
    var isOnline: Bool?
    var failed: [SendItem] = []
    var current: [Upload] = []
    var history: [PastSend] = []
    let pcName: String
    var speed: Double?
    var secondsLeft: Double?
    var isMostCompatible = false
    var actions = Actions()
    @State var asksToSendAll = false

    var body: some View {
        Page {
            hero
            if progress.phase == .idle {
                if isOnline == false { Note("Cannot reach the computer. Open LocalFlow on it, wake it if it is asleep, and check that both are on the same Wi-Fi.", .warning) }
                choices
            } else { sending }
            Card("Recent transfers", action: history.isEmpty ? nil : CardAction("View all", run: actions.showTransfers)) {
                if history.isEmpty { EmptyRow("History is empty.", systemImage: "waveform.path.ecg") } else { Rows(items: Array(history.prefix(3))) { PastSendRow(send: $0) } }
            }
        }
        .navigationTitle(Text(verbatim: "LocalFlow"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { BrandName() } }
    }

    // MARK: - the computer, and the one main action

    private var hero: some View {
        Hero {
            Label { Text(heroChip) } icon: { Image(systemName: progress.phase == .idle && isOnline == false ? "wifi.exclamationmark" : "wifi") }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.white.opacity(0.16), in: .capsule)
            Text(verbatim: pcName).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.4).accessibilityAddTraits(.isHeader)
            if progress.phase == .idle {
                Text("Your files. Your devices. No internet.").font(.subheadline).foregroundStyle(.white.opacity(0.85))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(SendText.headline(progress)).font(.headline).monospacedDigit().contentTransition(.numericText())
                    ProgressLine(value: progress.fraction, isOnHero: true)
                    if let amount = SendText.amount(progress, speed: speed, secondsLeft: secondsLeft) { Text(verbatim: amount).font(.subheadline).monospacedDigit().foregroundStyle(.white.opacity(0.85)) }
                }
                .accessibilityElement(children: .combine)
            }
            VStack(spacing: 4) {
                mainButton
                if case .stopped = progress.phase, progress.hasRest || progress.needsReselect > 0 {
                    Button(action: actions.cancel) { Text("Cancel this send").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
                }
            }
            .padding(.top, 6)
        }
    }

    private var heroChip: LocalizedStringResource {
        guard progress.phase == .idle else { return SendText.chip(progress) }
        return switch isOnline {
        case nil: "Looking for the computer…"
        case true?: "Connected"
        case false?: "Not reachable"
        }
    }

    @ViewBuilder private var mainButton: some View {
        switch progress.phase {
        case .idle:
            switch photos {
            case .known(let scan) where scan.photosNotSent > 0: HeroButton("Send \(scan.photosNotSent) photos and videos", systemImage: "paperplane") { actions.send(scan.notSent) }
            case .known, .refused: HeroButton("Choose photos", systemImage: "photo.on.rectangle", action: actions.choose)
            case .notAsked: HeroButton("Send my photos", systemImage: "paperplane", action: actions.allowPhotos)
            case .looking: EmptyView()
            }
        case .stopped(let reason) where progress.hasRest: HeroButton(SendText.goOn(reason), systemImage: "arrow.clockwise", action: actions.resume)
        case .stopped where progress.needsReselect > 0: HeroButton("Choose them again", systemImage: "photo.on.rectangle", action: actions.chooseAgain)
        case .stopped, .finished: HeroButton("Done", systemImage: "checkmark", action: actions.close)
        case .preparing, .waitingForApproval, .sending, .reconnecting: HeroButton("Stop", systemImage: "stop.fill", action: actions.stop)
        case .signedOut: EmptyView()
        }
    }

    // MARK: - nothing is being sent

    @ViewBuilder private var choices: some View {
        switch photos {
        case .notAsked:
            Card("Photos and videos") {
                Text("Send every photo and video on this iPhone at once. LocalFlow reads them from your library, so it asks for access first.").foregroundStyle(Color(.muted))
                SecondaryButton("Choose photos", systemImage: "photo.on.rectangle", action: actions.choose)
                asSeen
            }
        case .refused:
            Card("Photos and videos") {
                Text("To send all photos at once, LocalFlow needs access to your photos.").foregroundStyle(Color(.muted))
                SecondaryButton("Open Settings", systemImage: "gearshape", action: actions.openSettings)
                asSeen
            }
        case .looking(let n):
            Card("Photos and videos") {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking through your photos… \(n)").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        case .known(let scan):
            Card("Photos and videos") {
                if !scan.newest.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(scan.newest, id: \.self) { id in Color.clear.aspectRatio(1, contentMode: .fit).overlay { PhotoThumb(assetID: id) }.frame(maxWidth: 64) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Beside {
                    if PhotoText.isAllSent(scan) { Avatar(systemImage: "checkmark", kind: .good) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(PhotoText.status(scan)).font(.title3.bold()).foregroundStyle(Color(.ink))
                        if !scan.notSent.isEmpty { Text(verbatim: PhotoText.amount(scan.notSent)).font(.subheadline).foregroundStyle(Color(.muted)) }
                    }
                }
                .accessibilityElement(children: .combine)
                if scan.isLimited {
                    Note("LocalFlow can only see the photos you allowed. To send all of them, allow full access in Settings.", .warning)
                    SecondaryButton("Open Settings", systemImage: "gearshape", action: actions.openSettings)
                }
                if scan.unreadable > 0 { Note("\(scan.unreadable) photos could not be read and were not sent.", .warning) }
                if scan.photosNotSent > 0 { SecondaryButton("Choose photos", systemImage: "photo.on.rectangle", action: actions.choose) }
                if !scan.all.isEmpty, scan.photosNotSent < scan.photos - scan.unreadable {
                    SecondaryButton("Send all again", systemImage: "arrow.triangle.2.circlepath") { asksToSendAll = true }
                        .confirmationDialog("Files already on the computer will be there twice.", isPresented: $asksToSendAll, titleVisibility: .visible) {
                            Button("Send \(scan.photos - scan.unreadable) photos and videos") { actions.send(scan.all) }
                        } message: { Text(verbatim: PhotoText.amount(scan.all)) }
                }
                Text("When all are sent at once, Live Photos go with their video, and edited photos with the original. Hidden photos are not sent. Nothing is deleted from this iPhone.").font(.footnote).foregroundStyle(Color(.muted))
                if isMostCompatible || scan.isLimited { asSeen }
            }
        }
    }

    /// The picker hands over one file for each photo.
    private var asSeen: some View {
        Text("Photos you choose yourself are sent as you see them: without the video of a Live Photo, and without the original of an edited photo.").font(.footnote).foregroundStyle(Color(.muted))
    }

    // MARK: - a send

    @ViewBuilder private var sending: some View {
        if let detail = SendText.detail(progress, pc: pcName.unbroken) { Note(detail, isTrouble ? .warning : .info) }
        if progress.needsReselect > 0 { Note("\(progress.needsReselect) photos were not ready when LocalFlow closed.", .warning) }
        if progress.canceled > 0 { Note("\(progress.canceled) files were canceled on the computer.", .warning) }
        if progress.needsReselect > 0, progress.hasRest || progress.phase == .finished { SecondaryButton("Choose them again", systemImage: "photo.on.rectangle", action: actions.chooseAgain) }
        if !failed.isEmpty {
            Card("Not sent (\(progress.failed))") {
                Rows(items: Array(failed.prefix(3))) { FailedRow(item: $0) }
                SecondaryButton("Try again", systemImage: "arrow.clockwise", action: actions.retry)
            }
        }
        if !current.isEmpty {
            Card("In progress") { Rows(items: current) { UploadRow(upload: $0) } }
        }
    }

    private var isTrouble: Bool { if case .stopped = progress.phase { true } else { progress.isPhoneFull } }
}
