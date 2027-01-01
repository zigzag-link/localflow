import LocalFlowCore
import SwiftUI

/// A file on its way.
struct UploadRow: View {
    let upload: Upload

    var body: some View {
        Beside {
            if upload.item.pick == nil { PhotoThumb(assetID: upload.item.assetID).frame(width: 42, height: 42) } else { Avatar(systemImage: "doc") }
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: upload.item.name ?? "–").font(.subheadline.weight(.semibold)).foregroundStyle(Color(.ink)).lineLimit(1).truncationMode(.middle)
                if let size = upload.item.size, size > 0 {
                    ProgressLine(value: Double(upload.sent) / Double(size))
                    Text(verbatim: SendText.part(upload.sent, of: size)).font(.footnote).monospacedDigit().foregroundStyle(Color(.muted))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A file that could not be sent.
struct FailedRow: View {
    let item: SendItem

    var body: some View {
        Beside {
            Avatar(systemImage: "exclamationmark.triangle", kind: .bad)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name ?? "–").font(.subheadline.weight(.semibold)).foregroundStyle(Color(.ink)).lineLimit(1).truncationMode(.middle)
                Text("Could not be opened or sent").font(.footnote).foregroundStyle(Color(.muted))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A send that is over.
struct PastSendRow: View {
    let send: PastSend

    var body: some View {
        Beside {
            Avatar(systemImage: "arrow.up", kind: kind)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(send.sent) files").font(.subheadline.weight(.semibold)).foregroundStyle(Color(.ink))
                Text("Sent to \(send.pcName.unbroken)").font(.footnote).foregroundStyle(Color(.muted))
                TimelineView(.everyMinute) { _ in
                    Text(verbatim: "\(send.date.formatted(.relative(presentation: .named))) · \(send.bytes.asSize)").font(.footnote).foregroundStyle(Color(.muted))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch kind {
            case .bad: Chip("Not sent (\(send.failed))", .bad)
            case .off: Chip("Canceled", .off)
            default: Chip("Done", .good)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var kind: Chip.Kind { send.outcome == .canceled ? .off : send.failed > 0 ? .bad : .good }
}

/// Rows with a line between them.
struct Rows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                if i > 0 { Divider().overlay(Color(.line)) }
                row(item)
            }
        }
    }
}

/// What a card says when it has nothing to show.
struct EmptyRow: View {
    let text: LocalizedStringResource
    let systemImage: String?
    init(_ text: LocalizedStringResource, systemImage: String? = nil) { self.text = text; self.systemImage = systemImage }

    var body: some View {
        let line = Text(text).font(.subheadline).foregroundStyle(Color(.muted))
        if let systemImage {
            VStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .padding(16)
                    .background(.brand(.soft), in: .rect(cornerRadius: 18))
                    .accessibilityHidden(true)
                line.multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        } else { line }
    }
}
