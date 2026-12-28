import Foundation

public enum HelperStart: Sendable {
    case started(any AdminHelper)
    case untrusted(HelperTrust)
    /// `sudo` turned the password down, so the helper never ran.
    case wrongPassword
    case failed(String)
}

/// The helper that `sudo` started for admin mode. One runs from entering admin mode until leaving it, and closing its
/// standard input ends it.
public final class HelperProcess: AdminHelper, @unchecked Sendable {
    private let process: Process
    private let input: FileHandle
    private let output: LineReader
    /// One request at a time: each answer is the next line.
    private let lock = NSLock()

    private init(process: Process, input: FileHandle, output: LineReader) {
        self.process = process
        self.input = input
        self.output = output
    }

    public static func start(
        password: String, onExit: @escaping @Sendable () -> Void
    ) async -> HelperStart {
        await start(password: password, sudo: URL(filePath: "/usr/bin/sudo"), onExit: onExit)
    }

    @concurrent static func start(
        password: String, sudo: URL, snapshot: @Sendable () -> HelperTrust.Snapshot? = HelperTrust.snapshot,
        onExit: @escaping @Sendable () -> Void
    ) async -> HelperStart {
        guard geteuid() != 0, isUsablePassword(password) else { return .failed("") }
        guard let helper = snapshot() else { return .untrusted(.refusal) }
        guard !Task.isCancelled else { return .failed("") }
        return await withCheckedContinuation { continuation in
            // Starting waits for sudo, which must not hold a thread of the concurrency pool.
            DispatchQueue.global().async {
                continuation.resume(returning: launch(password: password, sudo: sudo, helper: helper, onExit: onExit))
            }
        }
    }

    // Only the byte count and SHA-256 are arguments. No app path, file name or request becomes shell input.
    static let bootstrap = #"""
        set -eu
        umask 077
        cd /
        dir=$(/usr/bin/mktemp -d /private/var/db/Gari.XXXXXXXX)
        trap '/bin/rm -f "$dir/GariHelper"; /bin/rmdir "$dir"' EXIT
        trap 'exit 1' HUP INT TERM
        printf 'Gari transfer:' >&2
        /bin/dd iflag=fullblock bs="$1" count=1 > "$dir/GariHelper"
        hash=$(/usr/bin/openssl dgst -sha256 -r < "$dir/GariHelper")
        [ "${hash%% *}" = "$2" ]
        /bin/chmod 500 "$dir/GariHelper"
        "$dir/GariHelper"
        """#

    private static func launch(password: String, sudo: URL, helper: HelperTrust.Snapshot,
                               onExit: @escaping @Sendable () -> Void) -> HelperStart {
        let process = Process()
        let (input, output, errors) = (Pipe(), Pipe(), Pipe())
        let prompt = "Gari password:"
        process.executableURL = sudo
        process.currentDirectoryURL = URL(filePath: "/")
        process.arguments = ["-k", "-S", "-p", prompt, "--", "/bin/sh", "-p", "-c", bootstrap,
                             "Gari", String(helper.bytes.count), helper.digest]
        process.environment = ["LC_ALL": "C"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let writer = input.fileHandleForWriting
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return .failed("") }
        do {
            try process.run()
        } catch {
            return .failed(error.localizedDescription)
        }

        // A passwordless sudo must never pass the password to the bootstrap. A retry must never receive executable bytes.
        let diagnostics = errors.fileHandleForReading
        var error = ""
        var sent = false
        while error.utf8.count < 4096 {
            var descriptor = pollfd(fd: diagnostics.fileDescriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, 30_000) > 0 else { break }
            let chunk = diagnostics.availableData
            guard !chunk.isEmpty else { break }
            error += String(decoding: chunk, as: UTF8.self)
            if error.contains("Sorry, try again.") || error.contains("incorrect password attempt") ||
                (sent && error.contains(prompt)) {
                try? writer.close()
                return .wrongPassword
            }
            if error.hasSuffix("Gari transfer:") {
                guard sent, (try? writer.write(contentsOf: helper.bytes)) != nil else { break }
                DispatchQueue.global().async {
                    while !diagnostics.availableData.isEmpty {}
                }
                let reader = LineReader(output.fileHandleForReading)
                guard reader.next() == Data("ready".utf8) else { break }
                process.terminationHandler = { _ in onExit() }
                if !process.isRunning { onExit() }
                return .started(HelperProcess(process: process, input: writer, output: reader))
            }
            if error == prompt || error.hasSuffix("\n" + prompt) {
                guard (try? writer.write(contentsOf: Data((password + "\n").utf8))) != nil else { break }
                sent = true
                error = ""
            }
        }
        try? writer.close()
        process.waitUntilExit()
        return .failed("The admin helper did not start.")
    }

    public func send(_ request: HelperRequest) -> HelperResponse? {
        lock.withLock {
            guard let line = try? JSONEncoder().encode(request),
                  (try? input.write(contentsOf: line + Data("\n".utf8))) != nil,
                  let answer = output.next() else { return nil }
            return try? JSONDecoder().decode(HelperResponse.self, from: answer)
        }
    }

    public func stop() {
        lock.withLock { try? input.close() }
    }
}

/// Reads one line at a time, without the line break. Nil at the end.
private final class LineReader: @unchecked Sendable {
    private let handle: FileHandle
    private var buffer = Data()

    init(_ handle: FileHandle) {
        self.handle = handle
    }

    func next() -> Data? {
        while true {
            if let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = buffer[buffer.startIndex..<end]
                buffer = Data(buffer[(end + 1)...])
                return Data(line)
            }
            let chunk = handle.availableData
            if chunk.isEmpty { return nil }
            buffer += chunk
        }
    }
}
