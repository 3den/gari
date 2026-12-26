import Foundation

/// Moves one item to the Trash. Tests replace it.
public protocol Trash: Sendable {
    /// Throws when the item stays where it was.
    func move(_ url: URL) async throws
}

/// The system's own move, which never overwrites what is in the Trash and never deletes.
public struct SystemTrash: Trash {
    public init() {}

    public func move(_ url: URL) async throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }
}
