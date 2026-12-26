import Darwin

/// A place that collects caches or logs. The Time Machine view also suggests these places.
public struct CacheLocation: Sendable, Hashable {
    /// Relative to the home folder unless it starts with `/`.
    public var path: String
    public var label: String
    public var risk: RiskTier
    /// Every entry directly inside is a cache of its own, as under `~/Library/Caches`.
    public var eachEntry: Bool

    public init(_ path: String, _ label: String, risk: RiskTier = .safe, eachEntry: Bool = false) {
        self.path = path
        self.label = label
        self.risk = risk
        self.eachEntry = eachEntry
    }

    public func resolved(home: String) -> String {
        path.hasPrefix("/") ? path : home + "/" + path
    }

    /// The table. Adding a location is one row.
    public static func standard() -> [CacheLocation] {
        var rows = [
            CacheLocation(".npm/_cacache", "npm package cache"),
            CacheLocation("Library/Caches/go-build", "Go build cache"),
            CacheLocation(".cache/go-build", "Go build cache"),
            CacheLocation("Library/Caches/Homebrew", "Homebrew downloads"),
            CacheLocation("Library/Caches/pip", "pip cache"),
            CacheLocation(".cache/pip", "pip cache"),
            CacheLocation(".nvm/.cache", "Node installer archives"),
            CacheLocation(".pyenv/cache", "Python installer archives"),
            CacheLocation(".rbenv/cache", "Ruby installer archives"),
            CacheLocation(".rbenv/plugins/ruby-build/cache", "Ruby installer archives"),
            CacheLocation("Library/Developer/Xcode/DerivedData", "Xcode build products"),
            CacheLocation(".gradle/caches", "Gradle cache"),
            CacheLocation(".cargo/registry", "Cargo registry cache"),
            CacheLocation("Library/pnpm/store", "pnpm package store"),
            CacheLocation("Library/Caches/Yarn", "Yarn cache"),
            CacheLocation(".yarn/berry/cache", "Yarn cache"),
            CacheLocation("Library/Caches", "Application cache", eachEntry: true),
            CacheLocation(".cache", "Application cache", eachEntry: true),
            CacheLocation("/Library/Caches", "System-wide application cache", eachEntry: true),
            CacheLocation("Library/Logs", "Logs", eachEntry: true),
            CacheLocation("/Library/Logs", "System-wide logs", eachEntry: true),
        ]
        if let darwinCache = darwinUserCacheFolder() {
            rows.append(CacheLocation(darwinCache, "Application cache", eachEntry: true))
        }
        return rows
    }

    /// The per-user cache folder under `/private/var/folders`.
    static func darwinUserCacheFolder() -> String? {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: Int(PATH_MAX)) { buffer in
            guard confstr(_CS_DARWIN_USER_CACHE_DIR, buffer.baseAddress, buffer.count) > 0 else { return nil }
            return realPath(String(cString: buffer.baseAddress!))
        }
    }
}

/// Folders that apps fill with entries named after their bundle ID. Adding a folder is one row.
public let appDataFolders = [
    "Library/Application Support", "Library/Containers", "Library/Saved Application State", "Library/Preferences",
    "Library/HTTPStorages", "Library/Caches", "Library/WebKit", "Library/Application Scripts", "Library/Cookies", "Library/Logs",
    "/Library/Application Support", "/Library/Caches", "/Library/Preferences", "/Library/PrivilegedHelperTools",
]

/// Folders of dependencies and build products, which hold copies on purpose.
public let generatedFolders: Set<String> = [
    "node_modules", "bower_components", "vendor", "Pods", "Carthage", "venv", "__pycache__", "site-packages",
    "target", "build", "dist", "DerivedData",
]

/// Folders that a tool downloads or rebuilds, and that hold no settings, keys, or projects of the owner. The Time Machine
/// view suggests them beside the cache locations. Adding a folder is one row.
public let backupFolders = [
    "/opt/homebrew/Cellar", "Library/Developer/CoreSimulator/Caches", "Library/Caches", "Library/Logs", ".cache", ".npm",
    ".pnpm-store", ".vscode/extensions", ".cursor/extensions", ".nvm/versions", ".pyenv/versions", ".rustup/toolchains",
    ".bun/install/cache", ".ollama/models",
]

/// Folders that hold launch items.
public let launchItemFolders = ["Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]

extension [String] {
    /// The rows of a folder table as paths. A row is relative to the home folder unless it starts with `/`.
    func resolved(home: String) -> [String] {
        map { $0.hasPrefix("/") ? $0 : home + "/" + $0 }
    }
}

/// A folder that usually holds heavy leftovers. Its contents are reported by the unused-item rules whenever the scope covers it.
public struct JunkFolder: Sendable, Hashable {
    /// Relative to the home folder unless it starts with `/`.
    public var path: String
    public var label: String

    public init(_ path: String, _ label: String) {
        self.path = path
        self.label = label
    }

    public func resolved(home: String) -> String {
        path.hasPrefix("/") ? path : home + "/" + path
    }

    /// The table. Adding a folder is one row.
    public static let standard = [
        JunkFolder("Downloads", "Download"),
        JunkFolder("Library/Application Support/MobileSync/Backup", "iOS device backup"),
        JunkFolder("Library/Developer/Xcode/Archives", "Xcode archive"),
        JunkFolder("Library/Developer/Xcode/iOS DeviceSupport", "iOS device support files"),
        JunkFolder("Library/Developer/CoreSimulator/Devices", "Simulator device"),
    ]
}
