import Foundation
import LocalFlowCore

/// What the Send screen says for each state.
enum SendText {
    static func headline(_ p: SendProgress) -> LocalizedStringResource {
        switch p.phase {
        case .stopped: "Stopped. \(p.sent) of \(p.total) sent"
        case .finished where p.sent == p.total: "All files were sent"
        default: "\(p.sent) of \(p.total) sent"
        }
    }

    static func detail(_ p: SendProgress, pc: String) -> LocalizedStringResource? {
        switch p.phase {
        case .waitingForApproval: "Accept the files on \(pc) to continue"
        case .reconnecting: "Reconnecting…"
        case .preparing: p.hasSlowItems ? slow : "Getting photos ready"
        case .sending where p.prepared < p.total: p.hasSlowItems ? slow : "Getting the rest ready"
        case .stopped(.declined): "The computer declined the files."
        case .stopped(.noAnswer): "No answer from the computer. To be asked less: on the computer, open Settings and turn on “Accept files automatically from trusted devices”."
        case .stopped(.noSpace): "Not enough space on the computer."
        case .stopped(.unreachable): "Cannot reach the computer. Check that both are on the same Wi-Fi and LocalFlow is open on the PC."
        default: nil
        }
    }

    private static let slow: LocalizedStringResource = "Some files are taking longer. They may be downloading from iCloud."

    /// The button that goes on after a stop.
    static func goOn(_ reason: StopReason) -> LocalizedStringResource {
        switch reason {
        case .declined, .noAnswer: "Ask again"
        case .byPerson, .relaunched, .noSpace, .unreachable: "Send the rest"
        }
    }
}
