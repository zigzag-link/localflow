import Foundation

/// Where the computer is. The router may give it another address while a send is on its way.
public final class PCPlace: @unchecked Sendable { // everything goes through `lock`
    private let lock = NSLock()
    private var now: PCAddress
    /// Whose place it is. The key goes nowhere else: another device may have this address by now, or another Wi-Fi.
    let pcID: String?
    /// When the computer there last gave that ID.
    private var sureSince: ContinuousClock.Instant?

    public init(_ address: PCAddress, pcID: String? = nil) {
        now = address
        self.pcID = pcID
    }

    public var address: PCAddress {
        get { lock.withLock { now } }
        set { lock.withLock { now = newValue; sureSince = nil } }
    }

    var isSure: Bool { lock.withLock { sureSince.map { $0.duration(to: .now) < .seconds(10) } ?? false } }
    func isSure(of address: PCAddress) { lock.withLock { if now == address { sureSince = .now } } }
    func doubt() { lock.withLock { sureSince = nil } }
}

public struct PCClient: PCLink {
    public var address: PCAddress { place.address }
    private let place: PCPlace
    private let token: String?
    private let transport: any HTTPTransport

    public init(address: PCAddress, token: String?, transport: any HTTPTransport) { self.init(place: PCPlace(address), token: token, transport: transport) }

    public init(place: PCPlace, token: String?, transport: any HTTPTransport) {
        self.place = place
        self.token = token
        self.transport = transport
    }

    public func hello() async throws -> Hello {
        let data = try await call("GET", "/api/hello")
        guard let hello = try? JSONDecoder().decode(Hello.self, from: data), hello.app == "localflow", Self.isID(hello.id) else { throw PCError.notLocalFlow }
        return hello
    }

    /// Returns the id to ask `pairingStatus` about.
    public func requestPairing(code: String, name: String) async throws -> String {
        struct Answer: Decodable { let requestId: String }
        let data = try await call("POST", "/api/pair/request", body: ["code": code, "name": name], errors: [403: .wrongCode, 429: .tooManyAttempts])
        return try decode(Answer.self, data).requestId
    }

    public func pairingStatus(requestID: String) async throws -> PairStatus {
        struct Answer: Decodable { let status, name, id: String; let token, deviceId: String? }
        let a = try decode(Answer.self, await call("GET", "/api/pair/status", query: ["id": requestID]))
        switch a.status {
        case "pending": return .pending
        case "denied": return .denied
        case "approved":
            guard let token = a.token, let deviceID = a.deviceId, Self.isID(a.id) else { throw PCError.notLocalFlow }
            return .approved(token: token, deviceID: deviceID, pcName: a.name, pcID: a.id)
        default: return .expired
        }
    }

    /// The PC's name, when it still knows this phone.
    public func me() async throws -> String {
        struct Answer: Decodable { let name: String }
        return try decode(Answer.self, await call("GET", "/api/me")).name
    }

    // MARK: - sending

    public func offer(_ files: [OfferFile]) async throws -> Offer {
        struct Answer: Decodable { let offerId: String; let status: OfferState }
        let a = try decode(Answer.self, await call("POST", "/api/offer", body: ["files": files]))
        return Offer(id: a.offerId, state: a.status)
    }

    public func offerState(id: String) async throws -> OfferState {
        struct Answer: Decodable { let status: OfferState }
        return try decode(Answer.self, await call("GET", "/api/offer/status", query: ["id": id])).status
    }

    public func cancelOffer(id: String) async throws -> [Int] {
        struct Answer: Decodable { let saved: [String?] } // as the phone sent them, in the query
        return try decode(Answer.self, await call("POST", "/api/offer/cancel", body: ["id": id])).saved.compactMap { $0.flatMap(Int.init) }
    }

    public func uploadStatus(offer: String, name: String) async throws -> UploadStatus {
        try decode(UploadStatus.self, await call("GET", "/api/upload/status", query: ["offer": offer, "name": name]))
    }

    public func upload(offer: String, name: String, row: Int, offset: Int64, bodyFile: URL, progress: (@Sendable (Int64) -> Void)?) async throws -> String {
        struct Answer: Decodable { let saved: String?; let canceled: Bool?; let received: Int64? }
        try await makeSure()
        let request = uploadRequest(offer: offer, name: name, row: row, offset: offset)
        let (data, response) = try await reach { try await transport.send(request, bodyFile: bodyFile, progress: progress) }
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        switch response.statusCode {
        case 200: return answer?.saved ?? name
        case 400: throw PCError.mismatch(canceled: answer?.canceled ?? false)
        case 403: throw PCError.offerNotAccepted
        case 409: throw PCError.offsetMismatch(received: answer?.received ?? 0)
        case let status: throw Self.commonError(status)
        }
    }

    /// Also used as it is by the background session, which takes a request and a file.
    public func uploadRequest(offer: String, name: String, row: Int, offset: Int64) -> URLRequest {
        request("POST", "/api/upload", query: ["offer": offer, "name": name, "n": String(row), "offset": String(offset)])
    }

    // MARK: - receiving

    public func outbox() async throws -> [OutboxFile] {
        struct Answer: Decodable { let files: [OutboxFile] }
        return try decode(Answer.self, await call("GET", "/api/outbox")).files.filter { (0...1 << 50).contains($0.size) }
    }

    public func download(_ item: OutboxFile, to file: URL, limit: Int64, progress: (@Sendable (Int64) -> Void)?) async throws {
        if !FileManager.default.fileExists(atPath: file.path), !FileManager.default.createFile(atPath: file.path, contents: nil) { throw CocoaError(.fileWriteUnknown) }
        let have = Receiver.size(of: file)
        try await makeSure()
        var request = request("GET", "/api/download/\(item.id)", query: ["inline": "1"]) // inline: it stays on the list
        // Always a range, also from the start: PC 1.5.1 fails on an empty file without one.
        request.setValue("bytes=\(have)-", forHTTPHeaderField: "Range")
        let length: @Sendable (HTTPURLResponse) throws -> Int64 = { response in
            let range = response.value(forHTTPHeaderField: "Content-Range") ?? "", total = range.split(separator: "/").last.flatMap { Int64($0) }
            switch response.statusCode {
            case 206:
                guard let total, range.hasPrefix("bytes \(have)-"), total >= have, have == 0 || total == item.size else { throw PCError.changed }
                guard total - have <= limit else { throw CocoaError(.fileWriteOutOfSpace) } // it may be larger than it was on the list
                return total
            case 416: // nothing after what is here
                guard have == 0, total == 0 else { throw PCError.changed }
                return 0
            case let status: throw Self.commonError(status)
            }
        }
        let response = try await reach { try await transport.download(request, to: file, check: length, progress: progress) }
        guard try length(response) == Receiver.size(of: file) else { throw PCError.changed }
    }

    public func ack(id: String) async throws { _ = try await call("POST", "/api/outbox/ack", body: ["id": id]) }

    // MARK: - requests

    func request(_ method: String, _ path: String, query: [String: String] = [:]) -> URLRequest {
        var parts = URLComponents(url: address.baseURL, resolvingAgainstBaseURL: false)!
        parts.path = path
        if !query.isEmpty {
            // The PC reads the query as a form, where a bare + is a space.
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        if let token { request.setValue(token, forHTTPHeaderField: "x-lf-token") }
        return request
    }

    private func call(_ method: String, _ path: String, query: [String: String] = [:], body: (any Encodable)? = nil, errors: [Int: PCError] = [:]) async throws -> Data {
        try await makeSure()
        var request = request(method, path, query: query)
        request.timeoutInterval = 8
        if let body { request.httpBody = try JSONEncoder().encode(body) }
        let (data, response) = try await reach { try await transport.send(request, bodyFile: nil, progress: nil) }
        switch response.statusCode {
        case 200: return data
        case let status: throw errors[status] ?? Self.commonError(status)
        }
    }

    private static func commonError(_ status: Int) -> PCError {
        switch status {
        case 401: .unauthorized
        case 404: .notFound
        case 507: .noSpace
        default: .http(status)
        }
    }

    private func reach<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            place.doubt()
            throw PCError.unreachable
        }
    }

    /// Asks who is there, without the key, before the key is sent. Anyone else counts as the computer not being there.
    private func makeSure() async throws {
        guard let pcID = place.pcID, token != nil, !place.isSure else { return }
        let asked = place.address
        let id: String?
        do { id = try await PCClient(address: asked, token: nil, transport: transport).hello().id } catch is PCError { id = nil }
        guard id == pcID else { throw PCError.unreachable }
        place.isSure(of: asked)
    }

    /// The computer makes its ID of letters and digits. Here it also names folders.
    private static func isID(_ id: String) -> Bool { (1...64).contains(id.utf8.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw PCError.notLocalFlow }
    }
}
