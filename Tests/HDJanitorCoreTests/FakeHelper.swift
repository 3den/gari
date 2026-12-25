import Foundation
@testable import HDJanitorCore

/// Stands in for the helper: it answers in this process with the helper's own code, as the owner. For the length of each
/// request it opens the folders a test locked, as root could read them, and it gives the open files it was given.
/// The folders inside a locked one stay closed to writing, as another account's are, except while a move needs it.
final class FakeHelper: AdminHelper, @unchecked Sendable {
    private let helper: Helper
    /// Each locked path with the mode it is put back to.
    private let locked: [(path: String, mode: mode_t)]
    /// Each folder inside a locked one with its own mode.
    private let inside: [(path: String, mode: mode_t)]
    private let open: OpenFiles?
    /// Answered as a location that privacy protection guards, which root cannot open either.
    private let guarded: [String]
    private let lock = NSLock()
    private var log: [HelperRequest] = []
    private var isStopped = false

    init(home: String, protected: ProtectedLocations? = nil, locked: [String] = [], open: OpenFiles? = OpenFiles(),
         guarded: [String] = []) {
        helper = Helper(home: home, protected: protected)
        func mode(_ path: String) -> mode_t {
            var info = stat()
            lstat(path, &info)
            return info.st_mode & 0o7777
        }
        self.locked = locked.sorted().map { ($0, mode($0)) }
        var inside: [(path: String, mode: mode_t)] = []
        for (path, mode) in self.locked {
            chmod(path, 0o700)
            for case let relative as String in FileManager.default.enumerator(atPath: path) ?? .init() {
                var info = stat()
                if lstat(path + "/" + relative, &info) == 0, info.st_mode & S_IFMT == S_IFDIR {
                    inside.append((path + "/" + relative, info.st_mode & 0o7777))
                }
            }
            chmod(path, mode)
        }
        self.inside = inside
        self.open = open
        self.guarded = guarded
        setInside(writable: false)
        for (path, mode) in self.locked.reversed() { chmod(path, mode) }
    }

    var requests: [HelperRequest] { lock.withLock { log } }
    var stopped: Bool { lock.withLock { isStopped } }

    func send(_ request: HelperRequest) -> HelperResponse? {
        lock.withLock {
            log.append(request)
            switch request {
            case .openFiles:
                return .openFiles(open)
            case .walk(let path, _, _) where guarded.contains(where: { isInside(path, $0) }):
                return .walked(Listing(error: EPERM))
            default:
                // Outermost first, so that each one can be reached. Only a move needs to write, and a scan that judges
                // what needs administrator rights meanwhile must still find the folder closed to writing.
                let isMove = if case .move = request { true } else { false }
                for (path, _) in locked { chmod(path, isMove ? 0o755 : 0o555) }
                if isMove { setInside(writable: true) }
                defer {
                    if isMove { setInside(writable: false) }
                    for (path, mode) in locked.reversed() { chmod(path, mode) }
                }
                return helper.answerFromDisk(request)
            }
        }
    }

    /// Leaves the locked folders open to the owner, who locks them again.
    private func setInside(writable: Bool) {
        for (path, _) in locked { chmod(path, 0o700) }
        for (path, mode) in inside { chmod(path, writable ? mode : mode & ~0o222) }
    }

    func stop() {
        lock.withLock { isStopped = true }
    }
}
