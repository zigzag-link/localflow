import Foundation

/// Which prepared files go into the next offer. The PC wants every size in the offer, and a photo's size is
/// known only once it is prepared, so a big selection goes out in more than one.
public struct OfferPlanner: Sendable {
    public var firstBatchCount = 20
    public var firstBatchWait: TimeInterval = 2
    public var lowWater = 8
    public var maxFiles = 5000
    /// When everything will be ready this soon, one offer is worth the wait.
    public var waitForAllBelow: TimeInterval = 8
    /// Most offers of one send when the person at the PC has to approve each.
    public var offersWhenAsked = 2

    public init() {}

    public struct Situation {
        public var items: [SendItem]
        public var isWaitingForApproval: Bool
        public var pcAsks: Bool
        public var offersMade: Int
        public var firstPreparedAt: Date?
        public var preparedPerSecond: Double?
        /// Items that have been loading so long that nobody waits for them.
        public var stuck: Set<UUID>
        public var now: Date

        public init(items: [SendItem], isWaitingForApproval: Bool, pcAsks: Bool, offersMade: Int, firstPreparedAt: Date?, preparedPerSecond: Double?, stuck: Set<UUID>, now: Date) {
            self.items = items
            self.isWaitingForApproval = isWaitingForApproval
            self.pcAsks = pcAsks
            self.offersMade = offersMade
            self.firstPreparedAt = firstPreparedAt
            self.preparedPerSecond = preparedPerSecond
            self.stuck = stuck
            self.now = now
        }
    }

    public func next(_ s: Situation) -> [SendItem]? {
        guard !s.isWaitingForApproval else { return nil }
        let ready = Array(s.items.lazy.filter { $0.state == .prepared && $0.offerID == nil }.prefix(maxFiles))
        guard !ready.isEmpty else { return nil }
        let toCome = s.items.count { ($0.state == .picked || $0.state == .preparing) && !s.stuck.contains($0.id) }
        if toCome == 0 { return ready }
        if s.offersMade == 0 {
            if let rate = s.preparedPerSecond, rate > 0, Double(toCome) / rate <= waitForAllBelow { return nil }
            let hasWaited = s.firstPreparedAt.map { s.now.timeIntervalSince($0) >= firstBatchWait } ?? false
            return ready.count >= firstBatchCount || hasWaited ? ready : nil
        }
        if s.pcAsks, s.offersMade >= offersWhenAsked - 1 { return nil }
        return s.items.count { $0.state == .offered || $0.state == .uploading } <= lowWater ? ready : nil
    }
}
