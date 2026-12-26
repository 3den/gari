import Foundation

public struct CommandResult: Sendable, Hashable {
    /// The exit status. Negative when the command did not start.
    public var status: Int32
    public var output: String
    /// What the command wrote as errors, when they were collected apart from the output.
    public var errors = ""

    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }

    /// `sudo` turned the password down, so the command never ran.
    public var isWrongPassword: Bool {
        status != 0 && output.split(separator: "\n").contains { line in
            line == "Sorry, try again." || line.hasPrefix("sudo: ") && line.contains("incorrect password attempt")
        }
    }
}

/// Runs `tmutil`. Tests replace it.
public protocol TmutilRunner: Sendable {
    /// Passes each argument on unchanged. With a password the command runs as administrator, and its output holds the
    /// error text too.
    func run(_ arguments: [String], password: String?) async -> CommandResult
}

public struct SystemTmutil: TmutilRunner {
    static let tmutil = "/usr/bin/tmutil"
    /// Tests pass a stand-in, so that none runs the real one.
    let sudo: URL

    public init() {
        self.init(sudo: URL(filePath: "/usr/bin/sudo"))
    }

    init(sudo: URL) {
        self.sudo = sudo
    }

    public func run(_ arguments: [String], password: String?) async -> CommandResult {
        guard let password else { return await runProcess(URL(filePath: Self.tmutil), arguments) }
        guard geteuid() != 0, isExclusionChange(arguments), isUsablePassword(password) else {
            return CommandResult(status: -1, output: "")
        }
        // The app starts sudo itself, so macOS checks the app's Full Disk Access when tmutil runs. -k keeps no password
        // for later, -S reads it from standard input, and nothing after -- is an option of sudo.
        return await runProcess(
            sudo, ["-k", "-S", "-p", "", "--", Self.tmutil] + arguments, input: password + "\n",
            environment: ["LC_ALL": "C"], withErrors: true)
    }
}

/// The only commands that may run as administrator: one of the two exclusion verbs, with fixed paths.
func isExclusionChange(_ arguments: [String]) -> Bool {
    arguments.count > 2 && arguments[1] == "-p" && ExclusionChange(rawValue: arguments[0]) != nil
        && arguments.dropFirst(2).allSatisfy(isPlainPath)
}

/// A path that may become an argument of a command that runs as administrator.
func isPlainPath(_ path: String) -> Bool {
    path.hasPrefix("/") && !path.unicodeScalars.contains { $0.properties.generalCategory == .control }
}

/// `sudo` reads one line, so a line break would cut the password short.
func isUsablePassword(_ password: String) -> Bool {
    !password.isEmpty && !password.unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
}

/// Runs a program without a shell and collects its output. `input` goes to its standard input and nowhere else.
/// With `limit`, the program is ended after that many seconds, and what it wrote as errors is collected apart.
// shortcut: Foundation passes an accented letter on in its decomposed form, which names the same file on macOS volumes.
// Start the program with posix_spawn when an argument must arrive byte for byte.
func runProcess(_ executable: URL, _ arguments: [String], input: String? = nil, environment: [String: String]? = nil,
                withErrors: Bool = false, limit: TimeInterval? = nil) async -> CommandResult {
    await withCheckedContinuation { continuation in
        // The command can take a while, so the wait must not hold a thread of the concurrency pool.
        DispatchQueue.global().async {
            let process = Process()
            let output = Pipe()
            let standardInput = input.map { _ in Pipe() }
            let errors = limit.map { _ in Pipe() }
            process.executableURL = executable
            process.arguments = arguments
            if let environment { process.environment = environment }
            process.standardInput = standardInput ?? FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = withErrors ? output : errors ?? FileHandle.nullDevice
            // A program that exits without reading must not end the app with SIGPIPE.
            if let standardInput { _ = fcntl(standardInput.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) }
            do {
                try process.run()
            } catch {
                continuation.resume(returning: CommandResult(status: -1, output: error.localizedDescription))
                return
            }
            if let standardInput, let input {
                try? standardInput.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                try? standardInput.fileHandleForWriting.close()
            }
            let pid = process.processIdentifier
            let ending = DispatchWorkItem { kill(pid, SIGTERM) }
            if let limit { DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: ending) }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            ending.cancel()
            var result = CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
            // Read after the exit: a program that fills this pipe waits, and the limit ends it.
            if let errors { result.errors = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) }
            continuation.resume(returning: result)
        }
    }
}
