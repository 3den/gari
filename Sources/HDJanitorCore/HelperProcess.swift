import Foundation
import os

public enum HelperStart: Sendable {
    case started(any AdminHelper)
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

    /// Starts `sudo` without a shell, with the helper as its only argument, and writes the password to its standard input
    /// once. `onExit` hears when the helper ends, whatever the reason. Tests pass a stand-in for `sudo`.
    public static func start(
        password: String, sudo: URL = URL(filePath: "/usr/bin/sudo"),
        helper: URL = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "HDJanitorHelper") ?? URL(filePath: "/"),
        onExit: @escaping @Sendable () -> Void
    ) async -> HelperStart {
        guard geteuid() != 0, isUsablePassword(password) else { return .failed("") }
        return await withCheckedContinuation { continuation in
            // Starting waits for `sudo`, which must not hold a thread of the concurrency pool.
            DispatchQueue.global().async {
                continuation.resume(returning: launch(password: password, sudo: sudo, helper: helper, onExit: onExit))
            }
        }
    }

    private static func launch(password: String, sudo: URL, helper: URL, onExit: @escaping @Sendable () -> Void) -> HelperStart {
        let process = Process()
        let (input, output, errors) = (Pipe(), Pipe(), Pipe())
        process.executableURL = sudo
        // -k keeps no password for later, -S reads it from standard input, and nothing after -- is an option of sudo.
        process.arguments = ["-k", "-S", "-p", "", "--", helper.path(percentEncoded: false)]
        process.environment = ["LC_ALL": "C"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // A helper that exits must not end the app with SIGPIPE on the next request.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try process.run()
        } catch {
            return .failed(error.localizedDescription)
        }
        try? input.fileHandleForWriting.write(contentsOf: Data((password + "\n").utf8))

        // After a wrong password `sudo` reads the next line as another try, so its input is closed then.
        let written = OSAllocatedUnfairLock(initialState: Data())
        let drained = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            while case let chunk = errors.fileHandleForReading.availableData, !chunk.isEmpty {
                let text = written.withLock { $0 += chunk; return String(decoding: $0, as: UTF8.self) }
                if text.contains("Sorry, try again.") { try? input.fileHandleForWriting.close() }
            }
            drained.signal()
        }

        let reader = LineReader(output.fileHandleForReading)
        if reader.next() == Data("ready".utf8) {
            process.terminationHandler = { _ in onExit() }
            if !process.isRunning { onExit() }
            return .started(HelperProcess(process: process, input: input.fileHandleForWriting, output: reader))
        }
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        drained.wait()
        let result = CommandResult(status: process.terminationStatus, output: written.withLock { String(decoding: $0, as: UTF8.self) })
        return result.isWrongPassword ? .wrongPassword : .failed(result.output)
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
