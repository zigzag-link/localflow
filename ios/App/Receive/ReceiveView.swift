import LocalFlowCore
import QuickLook
import SwiftUI

struct ReceiveScreen: View {
    let model: ReceiveModel
    let isOnline: Bool?
    @State private var opened: URL?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let _ = model.looks
        ReceiveContent(state: model.state, isOnline: isOnline, playing: model.player.playing, url: model.url,
                       actions: .init(open: { opened = model.url(of: $0); if opened == nil { model.look() } }, play: model.play, retry: model.retry, clear: model.clearHistory,
                                      toggle: model.player.toggle, seek: model.player.seek, stop: model.player.stop))
            .quickLookPreview($opened)
            .onChange(of: phase) { if phase == .active { model.look() } }
    }
}

/// What the computer sent: on its way, here, and what did not come.
struct ReceiveContent: View {
    struct Actions {
        var open: (ReceivedItem) -> Void = { _ in }
        var play: (ReceivedItem) -> Void = { _ in }
        var retry: () -> Void = {}
        var clear: () -> Void = {}
        var toggle: () -> Void = {}
        var seek: (Double) -> Void = { _ in }
        var stop: () -> Void = {}
    }

    let state: ReceiveState
    var isOnline: Bool?
    var playing: AudioPlayer.Playing?
    var url: (ReceivedItem) -> URL? = { $0.fileName.map { URL(filePath: $0) } }
    var actions = Actions()
    @State private var asksToClear = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Page {
            if isOnline == false {
                Note("Cannot reach the computer. Open LocalFlow on it, wake it if it is asleep, and check that both are on the same Wi-Fi.", .warning)
            }
            if state.isActive {
                Card("In progress") {
                    Rows(items: state.current) { IncomingRow(file: $0) }
                    if state.waiting > 0 { Text("\(state.waiting) more files are waiting.").font(.footnote).monospacedDigit().foregroundStyle(Color(.muted)) }
                }
            }
            if !state.failed.isEmpty {
                Card("Not received (\(state.failed.count))") {
                    Rows(items: state.failed) { NotReceivedRow(file: $0) }
                    SecondaryButton("Try again", systemImage: "arrow.clockwise", action: actions.retry)
                }
            }
            if !state.items.isEmpty || (!state.isActive && state.failed.isEmpty && isOnline != false) { Card("From the computer", action: state.items.isEmpty ? nil : CardAction("Clear list") { asksToClear = true }) {
                if state.items.isEmpty { EmptyRow("Nothing yet. On the computer, open Send and choose this iPhone.", systemImage: "arrow.down.to.line") } else {
                    Rows(items: state.items) { item in
                        ReceivedRow(item: item, url: item.target == .files ? url(item) : nil, isPlaying: playing?.isPlaying == true && playing?.id == item.id,
                                    open: { actions.open(item) }, play: { actions.play(item) })
                    }
                }
            }
            .confirmationDialog("The files on this iPhone stay. Only this list is cleared.", isPresented: $asksToClear, titleVisibility: .visible) {
                Button("Clear list", role: .destructive, action: actions.clear)
            } }
            Text("Files come while LocalFlow is open. Photos and videos go to Photos, and everything else to the Files app, in the folder LocalFlow.")
                .font(.footnote).foregroundStyle(Color(.muted)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if let playing { PlayerBar(playing: playing, toggle: actions.toggle, seek: actions.seek, stop: actions.stop) } }
        .navigationTitle("Receive")
        .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic) // a large title does not wrap
    }
}

private struct IncomingRow: View {
    let file: Incoming

    var body: some View {
        Beside {
            Avatar(systemImage: FileIcon.name(for: file.name))
            VStack(alignment: .leading, spacing: 6) {
                FileName((file.name as NSString).lastPathComponent)
                if file.size > 0 {
                    ProgressLine(value: Double(file.received) / Double(file.size))
                    Text(verbatim: SendText.part(min(file.received, file.size), of: file.size)).font(.footnote).monospacedDigit().foregroundStyle(Color(.muted))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct NotReceivedRow: View {
    let file: NotReceived

    var body: some View {
        Beside {
            Avatar(systemImage: "exclamationmark.triangle", kind: .bad)
            VStack(alignment: .leading, spacing: 2) {
                FileName((file.name as NSString).lastPathComponent)
                Text(reason).font(.footnote).foregroundStyle(Color(.muted))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var reason: LocalizedStringResource {
        switch file.reason {
        case .phoneFull: "There is not enough free space on this iPhone."
        case .gone: "No longer on the computer."
        case .other: "Could not be received."
        }
    }
}

private struct ReceivedRow: View {
    let item: ReceivedItem
    /// Where it is, when it is in Files and still there.
    let url: URL?
    let isPlaying: Bool
    let open: () -> Void
    let play: () -> Void

    var body: some View {
        Beside {
            if let url {
                if Kinds.isAudio(item.name) {
                    IconButton(isPlaying ? "Pause" : "Play", systemImage: isPlaying ? "pause.fill" : "play.fill", isFilled: true, action: play).accessibilityValue(Text(verbatim: item.name))
                    words
                } else {
                    Button(action: open) { HStack(spacing: 12) { Avatar(systemImage: FileIcon.name(for: item.name)); words }.contentShape(.rect) }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the file")
                }
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold)).foregroundStyle(.tint).frame(width: 44, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Share \(item.name)")
            } else {
                Avatar(systemImage: FileIcon.name(for: item.name), kind: item.target == .photos ? .active : .off)
                words
            }
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            FileName(item.name)
            Text(place).font(.footnote).foregroundStyle(Color(.muted))
            TimelineView(.everyMinute) { _ in
                Text(verbatim: "\(item.time.formatted(.relative(presentation: .named))) · \(item.size.asSize)").font(.footnote).foregroundStyle(Color(.muted))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var place: LocalizedStringResource {
        if item.target == .photos { return "In Photos" }
        guard url != nil else { return "Moved or deleted" }
        return switch item.detour {
        case nil: "In the Files app"
        case .noAccess: "In the Files app, because LocalFlow may not add to Photos"
        case .refused: "In the Files app, because Photos could not take it"
        }
    }
}

/// What is being played, above the tabs.
private struct PlayerBar: View {
    let playing: AudioPlayer.Playing
    let toggle: () -> Void
    let seek: (Double) -> Void
    let stop: () -> Void
    /// While the finger is on the line.
    @State private var wanted: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                IconButton(playing.isPlaying ? "Pause" : "Play", systemImage: playing.isPlaying ? "pause.fill" : "play.fill", isFilled: true, action: toggle).disabled(playing.isBroken).opacity(playing.isBroken ? 0.45 : 1)
                FileName(playing.name).frame(maxWidth: .infinity, alignment: .leading)
                IconButton("Close", systemImage: "xmark", action: stop)
            }
            if playing.isBroken { Text("This file cannot be played here. You can share it with another app.").font(.footnote).foregroundStyle(Color(.badInk)) } else if playing.duration > 0 {
                Slider(value: Binding { wanted ?? min(playing.time, playing.duration) } set: { wanted = $0 }, in: 0...playing.duration) { Text("Position") } onEditingChanged: { isHeld in
                    if !isHeld, let wanted { seek(wanted); self.wanted = nil }
                }
                .accessibilityValue(Text(verbatim: Self.clock(playing.time)))
                HStack {
                    Text(verbatim: Self.clock(wanted ?? playing.time))
                    Spacer()
                    Text(verbatim: Self.clock(playing.duration))
                }
                .font(.caption).monospacedDigit().foregroundStyle(Color(.muted)).accessibilityHidden(true)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1) // it must not cover the list
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// A round button with only a picture on it.
private struct IconButton: View {
    private let title: LocalizedStringKey
    private let systemImage: String
    private let isFilled: Bool
    private let action: () -> Void

    init(_ title: LocalizedStringKey, systemImage: String, isFilled: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.isFilled = isFilled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isFilled ? AnyShapeStyle(.white) : AnyShapeStyle(Color(.muted)))
                .frame(width: 44, height: 44)
                .background(isFilled ? AnyShapeStyle(.brand(.fill)) : AnyShapeStyle(.clear), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// One line, with the end of the name still there.
private struct FileName: View {
    private let name: String
    init(_ name: String) { self.name = name }

    var body: some View { Text(verbatim: name).font(.subheadline.weight(.semibold)).foregroundStyle(Color(.ink)).lineLimit(1).truncationMode(.middle) }
}

private enum FileIcon {
    static func name(for file: String) -> String {
        if Kinds.isAudio(file) { return "music.note" }
        if Kinds.isVideo(file) { return "video" }
        return Kinds.target(for: file) == .photos ? "photo" : "doc"
    }
}
