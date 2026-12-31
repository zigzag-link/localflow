import Foundation
import SwiftUI
import LocalFlowCore

/// What the Send screen says for each state.
enum SendText {
    static func headline(_ p: SendProgress) -> LocalizedStringResource {
        switch p.phase {
        case .stopped: "Stopped. \(p.sent) of \(p.total) sent"
        case .finished where p.sent == p.total: "All \(p.total) files are on the computer"
        default: "\(p.sent) of \(p.total) sent"
        }
    }

    static func detail(_ p: SendProgress, pc: String) -> LocalizedStringResource? {
        switch p.phase {
        case .waitingForApproval: "Accept the files on \(pc) to continue"
        case .reconnecting: "Reconnecting…"
        case .preparing, .sending:
            if p.isPhoneFull { "This iPhone is almost full. Free some space to go on." }
            else if p.late > 0, p.prepared + p.failed + p.late >= p.total { "The last \(p.late) are being downloaded from iCloud" }
            else if p.phase == .preparing { "Getting photos ready" }
            else { nil }
        case .stopped(.declined): "The computer declined the files."
        case .stopped(.noAnswer): "No answer from the computer. To be asked less: on the computer, open Settings and turn on “Accept files automatically from trusted devices”."
        case .stopped(.noSpace): "Not enough space on the computer."
        case .stopped(.unreachable): "Cannot reach the computer. Check that both are on the same Wi-Fi and LocalFlow is open on the PC."
        default: nil
        }
    }

    /// "1.2 GB of 48 GB", once every size is known.
    static func bytes(_ p: SendProgress) -> String? {
        guard let total = p.bytesTotal, total > 0 else { return nil }
        return "\(p.bytesSent.formatted(.byteCount(style: .file))) / \(total.formatted(.byteCount(style: .file)))"
    }

    /// The button that goes on after a stop.
    static func goOn(_ reason: StopReason) -> LocalizedStringKey {
        switch reason {
        case .declined, .noAnswer: "Ask again"
        case .byPerson, .relaunched, .noSpace, .unreachable: "Send the rest"
        }
    }
}
