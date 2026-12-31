import Foundation
import SwiftUI
import LocalFlowCore

/// What the app says for each state of a send.
enum SendText {
    static func headline(_ p: SendProgress) -> LocalizedStringResource {
        switch p.phase {
        case .stopped: "Stopped. \(p.sent) of \(p.total) files sent"
        case .finished where p.sent == p.total: "All \(p.total) files are on the computer"
        default: "\(p.sent) of \(p.total) files sent"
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

    /// The short state on the computer's card, as the status chips on Windows.
    static func chip(_ p: SendProgress) -> LocalizedStringResource {
        switch p.phase {
        case .waitingForApproval: "Waiting for approval"
        case .reconnecting: "Reconnecting…"
        case .stopped, .signedOut: "Stopped"
        case .finished: "Done"
        default: "Transferring"
        }
    }

    /// "1.2 GB of 48 GB · 24 MB/s · About 12 minutes left", as far as it is known.
    static func amount(_ p: SendProgress, speed: Double?, secondsLeft: Double?) -> String? {
        guard let total = p.bytesTotal, total > 0 else { return nil }
        var parts = [part(p.bytesSent, of: total)]
        if let speed { parts.append("\(Int64(speed).formatted(.byteCount(style: .file)))/s") }
        if let secondsLeft { parts.append(String(localized: left(secondsLeft))) }
        return parts.joined(separator: " · ")
    }

    static func part(_ sent: Int64, of total: Int64) -> String {
        String(localized: "\(min(sent, total).formatted(.byteCount(style: .file))) of \(total.formatted(.byteCount(style: .file)))")
    }

    /// In whole minutes, rounded up: a guess should not look like a clock.
    static func left(_ seconds: Double) -> LocalizedStringResource {
        guard seconds >= 60 else { return "Less than a minute left" }
        let minutes = (seconds / 60).rounded(.up)
        return "About \(Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .wide))) left"
    }

    /// The button that goes on after a stop.
    static func goOn(_ reason: StopReason) -> LocalizedStringKey {
        switch reason {
        case .declined, .noAnswer: "Ask again"
        case .byPerson, .relaunched, .noSpace, .unreachable: "Send the rest"
        }
    }
}

extension String {
    /// A computer's name such as DESKTOP-ONE does not break at its hyphen.
    var unbroken: String { replacingOccurrences(of: "-", with: "\u{2011}") }
}
