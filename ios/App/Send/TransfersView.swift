import LocalFlowCore
import SwiftUI

/// The transfer center of the Windows app: what is on its way, what is over, and what went wrong.
struct TransfersContent: View {
    let progress: SendProgress
    var current: [Upload] = []
    var failed: [SendItem] = []
    var history: [PastSend] = []
    let pcName: String
    var speed: Double?
    var secondsLeft: Double?
    var stop: () -> Void = {}
    var retry: () -> Void = {}
    var clearHistory: () -> Void = {}
    @State var asksToClear = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Page {
            Card("In progress", action: progress.isActive ? CardAction("Stop", run: stop) : nil) {
                if progress.isActive {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(SendText.headline(progress)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Color(.ink))
                        ProgressLine(value: progress.fraction)
                        if let amount = SendText.amount(progress, speed: speed, secondsLeft: secondsLeft) { Text(verbatim: amount).font(.footnote).monospacedDigit().foregroundStyle(Color(.muted)) }
                        if let detail = SendText.detail(progress, pc: pcName.unbroken) { Text(detail).font(.footnote).foregroundStyle(Color(.muted)) }
                    }
                    .accessibilityElement(children: .combine)
                    if !current.isEmpty {
                        Divider().overlay(Color(.line))
                        Rows(items: current) { UploadRow(upload: $0) }
                    }
                } else { EmptyRow("Nothing is being sent now.", systemImage: "waveform.path.ecg") }
            }
            Card("History", action: history.isEmpty ? nil : CardAction("Clear history") { asksToClear = true }) {
                if history.isEmpty { EmptyRow("History is empty.") } else { Rows(items: history) { PastSendRow(send: $0) } }
            }
            .confirmationDialog("The files on the computer stay. Only this list is cleared.", isPresented: $asksToClear, titleVisibility: .visible) {
                Button("Clear history", role: .destructive, action: clearHistory)
            }
            Card("Error log") {
                if failed.isEmpty { EmptyRow("No errors.") } else {
                    Rows(items: failed) { FailedRow(item: $0) }
                    SecondaryButton("Try again", systemImage: "arrow.clockwise", action: retry)
                }
            }
        }
        .navigationTitle("Transfer center")
        .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic) // a large title does not wrap
    }
}
