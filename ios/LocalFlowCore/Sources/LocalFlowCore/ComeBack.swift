/// Tells when a send that lost the computer may go on by itself: once, after the computer was away and answers again.
/// Never after a stop by a person, a refusal or a full disk.
public struct ComeBack: Sendable {
    private var wasAway = false

    public init() {}

    /// The send will go on by itself. Not so when the computer answers all the time and only the files do not get through.
    public func isDue(_ progress: SendProgress) -> Bool { wasAway && progress.isWaitingForTheComputer }

    /// Called with every answer, or missing answer, of the computer.
    public mutating func goesOn(isOnline: Bool, _ progress: SendProgress) -> Bool {
        guard isOnline else { wasAway = true; return false }
        guard isDue(progress) else { return false }
        wasAway = false
        return true
    }
}

extension SendProgress {
    /// Something did not arrive yet and could still be sent.
    public var hasRest: Bool { sent + failed + needsReselect < total }

    public var isWaitingForTheComputer: Bool { phase == .stopped(.unreachable) && hasRest }
}
