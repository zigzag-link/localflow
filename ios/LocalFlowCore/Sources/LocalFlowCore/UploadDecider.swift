import Foundation

public enum UploadOutcome: Sendable, Equatable { case saved, error(PCError) }

public enum UploadAction: Sendable, Equatable {
    case markSent
    case askStatus(after: Double)
    case resume(offset: Int64)
    /// From the first byte, in the same offer. The answer to this one is judged by `afterProbe`.
    case restart
    /// The PC does not answer. Whether the file arrived is not known.
    case giveUp
    case fail(PCError)
    case canceledOnPC, needsNewOffer, signedOut
    /// The PC's receipt for the whole offer will tell.
    case leaveAmbiguous
}

/// What to do after each answer. A refusal is never taken to mean "already sent": PC 1.5.1 gives the same
/// answer for a file it has and for one a dead connection still holds.
public enum UploadDecider {
    /// Smaller files start again instead: a resume needs a second copy of the rest on the phone.
    public static let resumeMinimum: Int64 = 16 * 1024 * 1024
    public static let maxAttempts = 8

    public static func afterUpload(_ outcome: UploadOutcome, item: SendItem) -> UploadAction {
        switch outcome {
        case .saved: return .markSent
        case .error(let error):
            switch error {
            case .unauthorized: return .signedOut
            case .offerNotAccepted, .notFound: return .needsNewOffer
            case .mismatch(canceled: true): return .canceledOnPC
            case .mismatch: return item.attempts >= maxAttempts ? .leaveAmbiguous : .askStatus(after: Double(min(item.attempts, 5)))
            case .offsetMismatch(let received): return received > 0 && received <= item.size ?? received ? .resume(offset: received) : .restart
            case .unreachable, .http(500): return item.attempts >= maxAttempts ? .giveUp : .askStatus(after: Double(min(item.attempts + 1, 5)))
            default: return .fail(error)
            }
        }
    }

    public static func afterStatus(_ status: UploadStatus, item: SendItem) -> UploadAction {
        if status.canceled { return .canceledOnPC }
        if status.done == true { return .markSent }
        let size = item.size ?? 0
        return status.received > 0 && status.received <= size && size >= resumeMinimum ? .resume(offset: status.received) : .restart
    }

    public static func afterProbe(_ outcome: UploadOutcome, item: SendItem) -> UploadAction {
        outcome == .error(.mismatch(canceled: false)) ? .leaveAmbiguous : afterUpload(outcome, item: item)
    }
}
