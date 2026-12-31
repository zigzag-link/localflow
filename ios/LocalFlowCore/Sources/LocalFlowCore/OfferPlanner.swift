import Foundation

/// When to offer. The PC wants the exact size of every file in the offer. Where sizes are known before a file
/// is prepared, everything is offered at once; else a big choice goes out in more than one offer.
public struct OfferPlanner: Sendable {
    public var firstBatchCount = 20
    public var firstBatchWait: TimeInterval = 2
    public var lowWater = 8
    public static let maxFiles = 5000 // of the PC
    /// When every size will be known this soon, one offer is worth the wait.
    public var waitForAllBelow: TimeInterval = 8
    /// Offers of one send, when the person at the PC has to approve each, before stragglers are gathered up.
    public var offersWhenAsked = 2
    public var stragglers = 50

    public init() {}

    public struct Situation: Sendable {
        public var isWaitingForApproval = false
        public var pcAsks = false
        public var offersMade = 0
        /// Files that could be offered now.
        public var ready = 0
        /// Files whose size is still to come, and those of them that nobody waits for.
        public var toCome = 0, toComeLate = 0
        /// Offered and not sent yet.
        public var active = 0
        /// Nothing more can be prepared until something is sent.
        public var isHeld = false
        public var waited: TimeInterval = 0
        public var measuredPerSecond: Double?
        public init() {}
    }

    public func shouldOffer(_ s: Situation) -> Bool {
        guard !s.isWaitingForApproval, s.ready > 0 else { return false }
        if s.toCome == 0, s.toComeLate == 0 { return true }
        if s.isHeld { return s.active <= lowWater }
        if s.toCome == 0 {
            return s.active <= lowWater && (!s.pcAsks || s.offersMade < offersWhenAsked || s.ready >= stragglers)
        }
        if s.offersMade == 0 {
            if let rate = s.measuredPerSecond, rate > 0, Double(s.toCome) / rate <= waitForAllBelow { return false }
            return s.ready >= firstBatchCount || s.waited >= firstBatchWait
        }
        if s.pcAsks, s.offersMade >= offersWhenAsked - 1 { return false }
        return s.active <= lowWater
    }
}
