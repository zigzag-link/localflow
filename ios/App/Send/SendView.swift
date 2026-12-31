import LocalFlowCore
import SwiftUI

struct SendScreen: View {
    let model: SendModel
    let pcName: String
    @State private var isPicking = false
    @State private var isChoosing = false
    @State private var preselected: [String] = []
    @State private var wantsPicker = false
    @AppStorage(SendModel.mostCompatibleKey) private var isMostCompatible = false

    var body: some View {
        SendView(progress: model.progress, failed: model.failed, current: model.current, lastSent: model.lastSent, pcName: pcName,
                 actions: .init(sendPhotos: { isChoosing = true }, chooseAgain: { preselected = model.toReselect; isPicking = true },
                                stop: model.stop, resume: model.resume, retry: model.retry))
            .sheet(isPresented: $isChoosing, onDismiss: { if wantsPicker { wantsPicker = false; isPicking = true } }) {
                ChooseView(record: model.record, send: model.send) { preselected = []; wantsPicker = true }
            }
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
    }
}

struct SendView: View {
    struct Actions {
        var sendPhotos: () -> Void = {}
        var chooseAgain: () -> Void = {}
        var stop: () -> Void = {}
        var resume: () -> Void = {}
        var retry: () -> Void = {}
    }

    let progress: SendProgress
    var failed: [SendItem] = []
    var current: [SendItem] = []
    var lastSent: LastSent?
    let pcName: String
    var actions = Actions()

    var body: some View {
        List {
            if progress.phase == .idle { idle } else { sending }
        }
        .navigationTitle("Send")
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(progress.phase == .idle ? "Send photos" : isActive ? "Add photos" : "Send more photos", action: actions.sendPhotos)
                .padding()
                .background(.bar)
        }
    }

    private var isActive: Bool {
        switch progress.phase {
        case .preparing, .waitingForApproval, .sending, .reconnecting: true
        default: false
        }
    }

    @ViewBuilder private var idle: some View {
        Section {
            LabeledContent("Computer", value: pcName)
            if let lastSent {
                LabeledContent("Last sent") {
                    VStack(alignment: .trailing) {
                        Text("\(lastSent.count) files")
                        Text(lastSent.date, format: .relative(presentation: .named)).font(.footnote)
                    }
                }
            }
        } footer: {
            Text("Send all your photos and videos at once, or only those this computer does not have yet.")
        }
    }

    @ViewBuilder private var sending: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(SendText.headline(progress))
                    .font(.title.bold())
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .fixedSize(horizontal: false, vertical: true)
                if let total = progress.bytesTotal, total > 0 {
                    ProgressView(value: Double(min(progress.bytesSent, total)), total: Double(total))
                } else {
                    ProgressView(value: Double(progress.sent), total: Double(max(progress.total, 1)))
                }
                if let bytes = SendText.bytes(progress) { Text(verbatim: bytes).font(.subheadline).monospacedDigit() }
                if let detail = SendText.detail(progress, pc: pcName) {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            if isActive {
                Button("Stop", systemImage: "stop.circle", action: actions.stop)
            } else if case .stopped(let reason) = progress.phase, progress.sent + progress.failed + progress.needsReselect < progress.total {
                Button(action: actions.resume) { Text(SendText.goOn(reason)) }
            }
        } header: {
            Text("To \(pcName)").textCase(nil)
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
