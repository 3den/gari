import Foundation

public enum ScanScope: Sendable, Hashable {
    /// Only locations known to collect junk, with no open-ended walk.
    case quick
    /// The home folder, and the apps in `/Applications`.
    case home
    /// The startup disk from `/`.
    case entireDisk
    /// Folders the owner picked.
    case folders([URL])
}

public struct ScanOptions: Sendable, Hashable {
    public var scope = ScanScope.quick
    public var unusedAfterDays = 200
    /// The smallest unused item or unused app reported, in allocated bytes.
    public var heavyItemMinimum: Int64 = 100_000_000
    /// The smallest cache reported, in allocated bytes.
    public var cacheMinimum: Int64 = 10_000_000
    /// The shortest file that counts as a duplicate, in bytes of content.
    public var duplicateMinimum: Int64 = 1_000_000

    public init() {}
}

extension ScanScope {
    /// The folders a full walk starts from. A root inside another root is dropped. `quick` has none.
    public func roots(home: String) -> [String] {
        let all: [String]
        switch self {
        case .quick: all = []
        case .home: all = [home]
        case .entireDisk: all = ["/"]
        case .folders(let urls): all = urls.map { realPath($0.path(percentEncoded: false)) }
        }
        return outermost(all)
    }

    /// Whether a known junk location is part of this scope. `quick` covers every one.
    public func contains(_ path: String, home: String, applications: String = "/Applications") -> Bool {
        self == .quick || (self == .home && isInside(path, applications)) || roots(home: home).contains { isInside(path, $0) }
    }
}

/// True when `path` is `ancestor` or lies inside it.
func isInside(_ path: String, _ ancestor: String) -> Bool {
    path == ancestor || ancestor == "/" || path.hasPrefix(ancestor + "/")
}

/// The paths without repeats, and without those that lie inside another.
func outermost(_ paths: [String]) -> [String] {
    var kept: [String] = []
    for path in paths where !kept.contains(path) && !paths.contains(where: { $0 != path && isInside(path, $0) }) {
        kept.append(path)
    }
    return kept
}

/// The path with every symbolic link resolved, or the path unchanged when it does not exist.
func realPath(_ path: String) -> String {
    guard let real = realpath(path, nil) else { return path }
    defer { free(real) }
    return String(cString: real)
}
