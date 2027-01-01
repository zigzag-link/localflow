import Foundation
import LocalFlowCore
import Testing
@testable import LocalFlow

@Suite struct SaverTests {
    private struct Refused: Error {}
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func part() throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "part.jpg")
        try Data("x".utf8).write(to: file)
        return file
    }

    private func saver(mayAdd: Bool, isTaken: Bool) -> PhotoSaver {
        PhotoSaver(files: ReceivedFiles(folder: folder.appending(path: "Documents")), mayAdd: { mayAdd }, add: { _, _, _ in if !isTaken { throw Refused() } })
    }

    private func isInFiles(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: "Documents/\(name)").path) }

    @Test func photosTakesIt() async throws {
        let saved = try await saver(mayAdd: true, isTaken: true).save(part(), name: "a.jpg", to: .photos) { _ in }
        #expect(saved.target == .photos && saved.detour == nil && !isInFiles("a.jpg"))
    }

    @Test func deniedPhotosFallsBackToFiles() async throws {
        let saved = try await saver(mayAdd: false, isTaken: true).save(part(), name: "a.jpg", to: .photos) { _ in }
        #expect(saved.target == .files && saved.detour == .noAccess && saved.fileName == "a.jpg" && isInFiles("a.jpg"))
    }

    @Test func refusedByPhotosFallsBackToFiles() async throws {
        let saved = try await saver(mayAdd: true, isTaken: false).save(part(), name: "a.jpg", to: .photos) { _ in }
        #expect(saved.target == .files && saved.detour == .refused && isInFiles("a.jpg"))
    }

    /// The Files app shows the folder only with both keys.
    @Test func filesAppShowsTheFolder() {
        let info = Bundle.main.infoDictionary ?? [:]
        #expect(info["UIFileSharingEnabled"] as? Bool == true && info["LSSupportsOpeningDocumentsInPlace"] as? Bool == true)
        #expect(info["NSPhotoLibraryAddUsageDescription"] as? String != nil)
        #expect(info["UIBackgroundModes"] as? [String] == ["audio"])
    }
}
