import Foundation

public enum FindingCategory: String, Sendable, CaseIterable, Identifiable {
    case cache, unusedFile, unusedFolder, unusedApp, leftover, duplicate, malware

    public var id: Self { self }
}

public enum RiskTier: String, Sendable, CaseIterable {
    /// A tool or the system recreates it on demand.
    case safe
    /// Probably unneeded, but unique to this Mac, so the owner should look first.
    case review
    /// Removing it could break software, or the finding is uncertain.
    case caution
}

/// Enough of an item's scan-time state to tell later that it changed.
public struct Fingerprint: Sendable, Hashable {
    public var device: Int32
    public var inode: UInt64
    /// Allocated bytes: the file's own, or the whole tree of a folder with a hard-linked file counted at each of its names.
    public var size: Int64
    /// Nanoseconds since 1970: the file's modification time, or the latest one inside a folder.
    public var modified: Int64

    public init(device: Int32, inode: UInt64, size: Int64, modified: Int64) {
        self.device = device
        self.inode = inode
        self.size = size
        self.modified = modified
    }
}

public struct FindingItem: Sendable, Hashable {
    public var url: URL
    public var fingerprint: Fingerprint

    public init(url: URL, fingerprint: Fingerprint) {
        self.url = url
        self.fingerprint = fingerprint
    }

    var path: String { url.path(percentEncoded: false) }
}

public struct Finding: Sendable, Hashable, Identifiable {
    public var id: String
    public var category: FindingCategory
    /// What removing the finding would move.
    public var items: [FindingItem]
    /// Paths shown for context and never removed.
    public var related: [URL]
    /// Bytes allocated on disk.
    public var size: Int64
    public var lastUsed: Date?
    public var risk: RiskTier
    public var reason: String
    /// The `Detector.id` that produced it.
    public var detector: String
    /// The owner cannot move at least one item without administrator rights.
    public var needsAdmin: Bool

    public init(
        id: String, category: FindingCategory, items: [FindingItem], related: [URL] = [], size: Int64,
        lastUsed: Date? = nil, risk: RiskTier, reason: String, detector: String, needsAdmin: Bool
    ) {
        self.id = id
        self.category = category
        self.items = items
        self.related = related
        self.size = size
        self.lastUsed = lastUsed
        self.risk = risk
        self.reason = reason
        self.detector = detector
        self.needsAdmin = needsAdmin
    }
}

extension Finding {
    /// The item itself, or the folder that holds the items of a grouped finding.
    public var location: URL {
        guard items.count != 1, let first = items.first else { return items.first?.url ?? URL(filePath: "/") }
        var common = first.url.deletingLastPathComponent().pathComponents
        for item in items.dropFirst() {
            let other = item.url.deletingLastPathComponent().pathComponents
            common = Array(zip(common, other).prefix { $0 == $1 }.map(\.0))
        }
        return URL(filePath: NSString.path(withComponents: common), directoryHint: .isDirectory)
    }

    /// What Reveal in Finder shows. The items of a leftover or a duplicate can lie far apart, so each one is shown.
    public var revealed: [URL] {
        category == .leftover || category == .duplicate ? items.map(\.url) : [location]
    }
}

extension Sequence<Finding> {
    /// The list order: largest first, with the path as a stable tie-break.
    public func largestFirst() -> [Finding] {
        sorted { ($1.size, $0.id) < ($0.size, $1.id) }
    }
}

/// A location the scan could not read.
public struct ScanNote: Sendable, Hashable {
    public var location: URL
    public var reason: String

    public init(location: URL, reason: String) {
        self.location = location
        self.reason = reason
    }
}
