import Foundation

public enum PairingFailure: Error, Equatable, Sendable {
    case wrongCode, tooManyAttempts, declined, expired, unreachable
}

public enum PairingResult: Equatable, Sendable {
    case paired(token: String, deviceID: String, pcName: String, pcID: String)
    case failed(PairingFailure)
}

/// Sends the code, then waits for the person at the computer to approve.
public struct PairingFlow: Sendable {
    private static let tries = 180 // at 700 ms each, a little over the 2 minutes the PC waits
    private static let lostAnswersInARow = 5
    private let link: any PCLink
    private let pause: @Sendable () async throws -> Void

    public init(link: any PCLink, pause: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(700)) }) {
        self.link = link
        self.pause = pause
    }

    public func run(code: String, phoneName: String) async -> PairingResult {
        let id: String
        do { id = try await link.requestPairing(code: code, name: phoneName) } catch PCError.wrongCode {
            return .failed(.wrongCode)
        } catch PCError.tooManyAttempts {
            return .failed(.tooManyAttempts)
        } catch { return .failed(.unreachable) }

        var lost = 0
        for attempt in 1...Self.tries {
            do {
                switch try await link.pairingStatus(requestID: id) {
                case .approved(let token, let deviceID, let pcName, let pcID):
                    return .paired(token: token, deviceID: deviceID, pcName: pcName, pcID: pcID)
                case .denied: return .failed(.declined)
                case .expired: return .failed(.expired)
                case .pending: lost = 0
                }
            } catch PCError.notFound { return .failed(.expired) } catch {
                lost += 1
                if lost == Self.lostAnswersInARow { return .failed(.unreachable) }
            }
            if attempt < Self.tries { do { try await pause() } catch { return .failed(.expired) } }
        }
        return .failed(.expired)
    }

    /// The six digits a person typed, from any keyboard, with or without spaces.
    public static func code(typed text: String) -> String? {
        let digits = westernDigits(text).filter { !$0.isWhitespace }
        return digits.utf8.count == 6 && digits.utf8.allSatisfy { (48...57).contains($0) } ? digits : nil
    }
}

func westernDigits(_ text: String) -> String {
    String(text.map { c in c.isNumber ? c.wholeNumberValue.flatMap { (0...9).contains($0) ? Character(String($0)) : nil } ?? c : c })
}

extension PCAddress {
    /// An address as a person types it: with or without http://, the port, or a trailing slash.
    public init?(typed text: String) {
        var s = westernDigits(text).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("http://") { s.removeFirst(7) }
        if s.hasSuffix("/") { s.removeLast() }
        if !s.contains(":") { s += ":53318" }
        guard let address = QRLink("http://\(s)/")?.address else { return nil }
        self = address
    }
}
