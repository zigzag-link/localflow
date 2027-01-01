import UIKit

/// Keeps the screen on while anything needs it: a locked phone neither sends nor receives.
@MainActor enum Awake {
    private static var reasons: Set<String> = []

    static func keep(_ isNeeded: Bool, for reason: String) {
        if isNeeded { reasons.insert(reason) } else { reasons.remove(reason) }
        UIApplication.shared.isIdleTimerDisabled = !reasons.isEmpty
    }
}
