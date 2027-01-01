import LocalFlowCore
import SwiftUI

struct SendScreen: View {
    let model: SendModel
    let shop: Shop
    let pcName: String
    let showTransfers: () -> Void
    let showPlans: () -> Void
    @State private var sheet: Sheet?
    @AppStorage(SendModel.mostCompatibleKey) private var isMostCompatible = false
    /// Chosen in the Files app, and sent once its sheet is gone: the plans may come after it.
    @State private var files: [URL] = []
    /// Why the scanned address was not taken.
    @State private var scanProblem: LocalizedStringResource?
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var app

    private enum Sheet: Identifiable {
        case picker([String]), albums, number, files, scan, pay(WaitingSend)
        var id: Int { switch self { case .picker: 0; case .albums: 1; case .number: 2; case .pay: 3; case .scan: 4; case .files: 5 } }
    }

    var body: some View {
        HomeContent(progress: model.progress, photos: model.photos, isOnline: model.isOnline, failed: model.failed, current: model.current, history: model.history.sends, pcName: pcName,
                    speed: model.speed, secondsLeft: model.secondsLeft, isMostCompatible: isMostCompatible, leftOut: model.leftOut, freeLeft: shop.isPaid ? nil : shop.free.left, scanProblem: scanProblem, goesOnByItself: model.goesOnByItself,
                    isListing: model.isListing, foundNothing: model.foundNothing, shared: model.shared, sharedWaits: model.sharedWaits, newer: app.updates.newer,
                    actions: .init(send: model.send, choose: choose, chooseOther: { model.choose(nil) }, chooseAgain: { sheet = .picker(model.toReselect) }, showPlans: showPlans,
                                   openSettings: { openURL(URL(string: UIApplication.openSettingsURLString)!) },
                                   stop: model.stop, resume: model.resume, retry: model.retry, close: model.close, cancel: model.cancelSend, showTransfers: showTransfers,
                                   scanAgain: { scanProblem = nil; sheet = .scan }, sendShared: model.sendShared, deleteShared: model.deleteShared))
            .onChange(of: model.isOnline) { if model.isOnline == true { scanProblem = nil } }
            .sheet(item: shown, onDismiss: sendFiles) { which in
                switch which {
                case .picker(let ticked):
                    PhotoPicker(preselected: ticked, isMostCompatible: isMostCompatible) { results in
                        sheet = nil
                        model.pickedPhotos(results)
                    }
                    .ignoresSafeArea()
                case .files:
                    FilePicker { chosen in
                        let isGone = sheet == nil // it may close by itself first
                        files = chosen
                        sheet = nil
                        if isGone { sendFiles() }
                    }
                    .ignoresSafeArea()
                case .albums: AlbumsSheet { model.choose(.albums($0)) }
                case .number: NumberSheet { model.choose(.newest($0)) }
                case .scan:
                    QRScannerView(mayType: false) { link in
                        sheet = nil
                        Task { scanProblem = await app.move(to: link.address) }
                    }
                case .pay(let waiting): PaywallSheet(shop: shop, waiting: waiting)
                }
            }
    }

    private func sendFiles() {
        let chosen = files
        files = []
        model.pickedFiles(chosen)
    }

    /// One sheet for everything: the plans can follow the picker right away, and two sheets would get in each other's way.
    private var shown: Binding<Sheet?> {
        Binding { model.waiting.map(Sheet.pay) ?? sheet } set: { new in
            sheet = new
            if new == nil { model.waiting = nil }
        }
    }

    private func choose(_ way: WayToChoose) {
        if way == .byHand { sheet = .picker([]); return }
        if way == .files { sheet = .files; return }
        Task {
            guard await model.mayReadPhotos() else { return }
            switch way {
            case .all: model.choose(.all)
            case .albums: sheet = .albums
            case .number: sheet = .number
            case .byHand, .files: break
            }
        }
    }
}

enum WayToChoose { case all, albums, number, byHand, files }

/// What the app knows of the photos on this phone.
enum PhotoCounts {
    case notAsked, refused
    /// Nothing was chosen yet, so nothing was counted.
    case ready(isLimited: Bool)
    case looking(Int), known(PhotoScan)
}

struct HomeContent: View {
    struct Actions {
        var send: ([SendItem]) -> Void = { _ in }
        var choose: (WayToChoose) -> Void = { _ in }
        var chooseOther: () -> Void = {}
        var chooseAgain: () -> Void = {}
        var showPlans: () -> Void = {}
        var openSettings: () -> Void = {}
        var stop: () -> Void = {}
        var resume: () -> Void = {}
        var retry: () -> Void = {}
        var close: () -> Void = {}
        var cancel: () -> Void = {}
        var showTransfers: () -> Void = {}
        var scanAgain: () -> Void = {}
        var sendShared: () -> Void = {}
        var deleteShared: () -> Void = {}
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
    var leftOut = 0
    /// nil for someone who pays.
    var freeLeft: Int?
    var scanProblem: LocalizedStringResource?
    /// The computer is away, and the send waits for it.
    var goesOnByItself = false
    var isListing = false
    var foundNothing = false
    /// Came through the share sheet, and waits for the person.
    var shared: [SendItem] = []
    /// More came through the share sheet during this send.
    var sharedWaits = false
    var newer: StoreVersion?
    var actions = Actions()
    @State var asksToSendAll = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        BridgePage { sky } content: {
            mainButton
            if progress.phase == .idle {
                if let newer { Card { UpdateRow(version: newer) } }
                if isOnline == false {
                    Note("Cannot reach the computer. Open LocalFlow on it, wake it if it is asleep, and check that both are on the same Wi-Fi.", .warning)
                    scanAgain
                }
                if !shared.isEmpty { fromOtherApps }
                if isListing { listing } else {
                    if foundNothing { Note("There are no files in the folder you chose.", .warning) }
                    choices
                }
                if let freeLeft { FreeCard(left: freeLeft, showPlans: actions.showPlans) }
            } else { sending }
            Card("Recent transfers", action: history.isEmpty ? nil : CardAction("View all", run: actions.showTransfers)) {
                if history.isEmpty { EmptyRow("History is empty.", systemImage: "waveform.path.ecg") } else { Rows(items: Array(history.prefix(3))) { PastSendRow(send: $0) } }
            }
        }
        .navigationTitle(Text(verbatim: "LocalFlow"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { BrandName(isOnColor: true) } }
    }

    // MARK: - the computer, and how far the send is

    @ViewBuilder private var sky: some View {
        // very large text needs the room
        if !typeSize.isAccessibilitySize {
            Bridge(fraction: progress.percent ?? progress.fraction, isSending: progress.phase == .sending && !current.isEmpty, isAway: isAway, isDone: progress.isComplete)
        }
        Text(verbatim: pcName).font(progress.phase == .idle ? .title2.bold() : .headline).lineLimit(1).minimumScaleFactor(0.4).accessibilityAddTraits(.isHeader)
        Label { Text(heroChip) } icon: { Image(systemName: isAway ? "wifi.exclamationmark" : "wifi") }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.18), in: .capsule)
        if progress.phase != .idle {
            VStack(spacing: 4) {
                if let percent = progress.percent {
                    Text(percent, format: .percent.precision(.fractionLength(0))).font(.largeTitle.weight(.heavy)).monospacedDigit().contentTransition(.numericText()).animation(.default, value: percent)
                }
                Text(SendText.headline(progress)).font(progress.percent == nil ? .title3.bold() : .headline).monospacedDigit().contentTransition(.numericText())
                if let amount = SendText.amount(progress, speed: speed, secondsLeft: secondsLeft) { Text(verbatim: amount).font(.subheadline).monospacedDigit() }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var isAway: Bool { isOnline == false && (progress.phase == .idle || progress.phase == .stopped(.unreachable)) }

    private var heroChip: LocalizedStringResource {
        guard progress.phase == .idle else { return SendText.chip(progress) }
        return switch isOnline {
        case nil: "Looking for the computer…"
        case true?: "Connected"
        case false?: "Not reachable"
        }
    }

    // MARK: - the one main action

    @ViewBuilder private var mainButton: some View {
        switch progress.phase {
        case .idle:
            switch photos {
            case .known(let scan) where scan.photosNotSent > 0: PrimaryButton("Send \(scan.photosNotSent) photos and videos", systemImage: "paperplane") { actions.send(scan.notSent) }
            case .known: PrimaryButton("Choose something else", systemImage: "photo.on.rectangle", action: actions.chooseOther)
            case .notAsked, .refused, .ready, .looking: EmptyView() // the choices are right below
            }
        case .stopped(let reason) where progress.hasRest: PrimaryButton(SendText.goOn(reason), systemImage: "arrow.clockwise", action: actions.resume)
        case .stopped where progress.needsReselect > 0: PrimaryButton("Choose them again", systemImage: "photo.on.rectangle", action: actions.chooseAgain)
        case .stopped, .finished: PrimaryButton("Done", systemImage: "checkmark", action: actions.close)
        case .preparing, .waitingForApproval, .sending, .reconnecting: PrimaryButton("Stop", systemImage: "stop.fill", action: actions.stop)
        case .signedOut: EmptyView()
        }
        if case .stopped = progress.phase, progress.hasRest || progress.needsReselect > 0 {
            Button(action: actions.cancel) { Text("Cancel this send").font(.subheadline.weight(.semibold)).foregroundStyle(Color(.ink)).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }.buttonStyle(.plain)
                .padding(.vertical, -8)
        }
    }

    // MARK: - nothing is being sent

    private var listing: some View {
        Card("Files") {
            HStack(spacing: 12) {
                ProgressView()
                Text("Looking through the files…")
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var fromOtherApps: some View {
        Card("Shared with LocalFlow", action: CardAction("Delete", run: actions.deleteShared)) {
            Text(verbatim: PhotoText.amount(shared)).font(.subheadline).foregroundStyle(Color(.muted))
            SecondaryButton("Send", systemImage: "paperplane", action: actions.sendShared)
        }
    }

    @ViewBuilder private var choices: some View {
        switch photos {
        case .notAsked: ways(note: true)
        case .refused: ways(note: true, isRefused: true)
        case .ready(let isLimited): ways(note: isLimited || isMostCompatible, isLimited: isLimited)
        case .looking(let n):
            Card("Photos and videos", action: CardAction("Cancel", run: actions.chooseOther)) {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking through your photos… \(n)").monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        case .known(let scan):
            Card("Photos and videos", action: scan.photosNotSent > 0 ? CardAction("Choose something else", run: actions.chooseOther) : nil) {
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
                if scan.isLimited { limited }
                if scan.unreadable > 0 { Note("\(scan.unreadable) photos could not be read and were not sent.", .warning) }
                if !scan.isEnough, !scan.all.isEmpty, scan.photosNotSent < scan.photos - scan.unreadable {
                    SecondaryButton("Send all again", systemImage: "arrow.triangle.2.circlepath") { asksToSendAll = true }
                        .confirmationDialog("Files already on the computer will be there twice.", isPresented: $asksToSendAll, titleVisibility: .visible) {
                            Button("Send \(scan.photos - scan.unreadable) photos and videos") { actions.send(scan.all) }
                        } message: { Text(verbatim: PhotoText.amount(scan.all)) }
                }
                Text("Live Photos go with their video, and edited photos with the original. Hidden photos are not sent. Nothing is deleted from this iPhone.").font(.footnote).foregroundStyle(Color(.muted))
            }
        }
    }

    private func ways(note: Bool, isRefused: Bool = false, isLimited: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What do you want to send?").font(.headline).foregroundStyle(Color(.ink)).accessibilityAddTraits(.isHeader)
            if isRefused {
                Note("LocalFlow may not see your photos, so you can only choose them by hand. For all photos, albums or a number of photos, allow access in Settings.", .warning)
                SecondaryButton("Open Settings", systemImage: "gearshape", action: actions.openSettings)
            }
            if isLimited { limited }
            tiles(isRefused: isRefused)
            if note { asSeen }
            Text("Nothing is deleted from this iPhone.").font(.footnote).foregroundStyle(Color(.muted))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Two by two, and one under the other when the text is very large.
    @ViewBuilder private func tiles(isRefused: Bool) -> some View {
        let all = WayTile("All photos and videos", "What was not sent yet", systemImage: "photo.stack") { actions.choose(.all) }
        let albums = WayTile("Albums", "One or more", systemImage: "rectangle.stack") { actions.choose(.albums) }
        let number = WayTile("A number of photos", "The newest first", systemImage: "number") { actions.choose(.number) }
        let byHand = WayTile("By hand", "Tick the photos yourself", systemImage: "hand.tap") { actions.choose(.byHand) }
        let files = WayTile("Files", "Any file, or a whole folder", systemImage: "folder") { actions.choose(.files) }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(GridLayout(horizontalSpacing: 12, verticalSpacing: 12))
        layout {
            GridRow {
                all.disabled(isRefused).opacity(isRefused ? 0.45 : 1)
                albums.disabled(isRefused).opacity(isRefused ? 0.45 : 1)
            }
            GridRow {
                number.disabled(isRefused).opacity(isRefused ? 0.45 : 1)
                byHand
            }
            GridRow { files.gridCellColumns(2) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var limited: some View {
        Note("LocalFlow can only see the photos you allowed. To send all of them, allow full access in Settings.", .warning)
        SecondaryButton("Open Settings", systemImage: "gearshape", action: actions.openSettings)
    }

    /// The picker hands over one file for each photo.
    private var asSeen: some View {
        Text("Photos you choose by hand are sent as you see them: without the video of a Live Photo, and without the original of an edited photo.").font(.footnote).foregroundStyle(Color(.muted))
    }

    private var scanAgain: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let scanProblem { Note(scanProblem, .warning) }
            Text("The computer's address may have changed. Its QR code shows the new one.").font(.footnote).foregroundStyle(Color(.muted))
            SecondaryButton("Scan the QR code again", systemImage: "qrcode.viewfinder", action: actions.scanAgain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - a send

    @ViewBuilder private var sending: some View {
        if sharedWaits { Note("The files you shared with LocalFlow are sent after this.") }
        if leftOut > 0 { Note("\(leftOut) of the photos you chose are not part of this send.", .warning) }
        if let detail = SendText.detail(progress, pc: pcName.unbroken) { Note(detail, isTrouble ? .warning : .info) }
        if progress.isActive { Note("Keep LocalFlow open until it finishes.") }
        if goesOnByItself { Note("Keep LocalFlow open. The send goes on by itself when the computer is back.") }
        if progress.phase == .stopped(.unreachable), isOnline == false { scanAgain }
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
