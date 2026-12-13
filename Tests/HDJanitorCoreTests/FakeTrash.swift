import Foundation
import os
@testable import HDJanitorCore

/// Stands in for the Trash: it moves items into a folder of the fixture, records each call, and can fail.
final class FakeTrash: Trash {
    enum Failure { case none, denied, broken }

    struct State {
        var moved: [String] = []
        var failure = Failure.none
    }
    let state = OSAllocatedUnfairLock(initialState: State())
    let folder: String

    init(folder: String) {
        self.folder = folder
    }

    var moved: [String] { state.withLock { $0.moved } }

    func fail(_ failure: Failure) {
        state.withLock { $0.failure = failure }
    }

    func move(_ url: URL) async throws {
        switch state.withLock({ $0.failure }) {
        case .none: break
        case .denied: throw CocoaError(.fileWriteNoPermission)
        case .broken: throw CocoaError(.fileWriteUnknown)
        }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: URL(filePath: folder).appending(path: UUID().uuidString))
        state.withLock { $0.moved.append(url.path(percentEncoded: false)) }
    }
}
