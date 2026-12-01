import Foundation
import os
@testable import HDJanitorCore

/// Stands in for `tmutil`: it excludes by path and everything inside, keeps a settings file, and records each call.
final class FakeTmutil: TmutilRunner {
    struct State {
        var excluded: Set<String> = []
        /// Excluded by macOS itself, so never in the settings file.
        var builtIn: Set<String> = []
        /// The calls that ran as administrator.
        var elevated: [[String]] = []
        /// Every password an elevated call was given.
        var passwords: [String] = []
        /// The only password that is accepted. Nil accepts any.
        var rightPassword: String?
        /// What an elevated call returns instead of working.
        var answer: CommandResult?
        /// What `isexcluded` returns instead of working.
        var statusAnswer: CommandResult?
        /// Paths an elevated call leaves as they are.
        var stuck: Set<String> = []
    }
    let state: OSAllocatedUnfairLock<State>
    let settings: String

    init(settings: String, excluded: Set<String> = []) throws {
        self.settings = settings
        state = OSAllocatedUnfairLock(initialState: State(excluded: excluded))
        try write(excluded)
    }

    /// What `sudo` prints for a wrong password, when its input then ends.
    static let wrongPassword = CommandResult(
        status: 1, output: "Sorry, try again.\nsudo: no password was provided\nsudo: 1 incorrect password attempt\n")

    var elevated: [[String]] { state.withLock { $0.elevated } }
    var passwords: [String] { state.withLock { $0.passwords } }

    func write(_ paths: Set<String>) throws {
        let content = ["SkipPaths": paths.sorted()]
        try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0).write(to: URL(filePath: settings))
    }

    func run(_ arguments: [String], password: String?) async -> CommandResult {
        let paths = arguments.dropFirst(password == nil ? 1 : 2)
        guard let password else {
            return state.withLock { state in
                state.statusAnswer ?? CommandResult(status: 0, output: paths.map { path in
                    let isExcluded = state.excluded.union(state.builtIn).contains { isInside(path, $0) }
                    let exists = FileManager.default.fileExists(atPath: path)
                    return (exists ? isExcluded ? "[Excluded]  " : "[Included]  " : "[UNKNOWN]   ") + path + "\n"
                }.joined())
            }
        }
        let isRefused = state.withLock { state in
            state.passwords.append(password)
            return state.rightPassword != nil && state.rightPassword != password
        }
        if isRefused { return Self.wrongPassword }
        let (answer, excluded) = state.withLock { state in
            state.elevated.append(arguments)
            if state.answer == nil {
                let changing = Set(paths).subtracting(state.stuck)
                if arguments[0] == "addexclusion" { state.excluded.formUnion(changing) } else { state.excluded.subtract(changing) }
            }
            return (state.answer, state.excluded)
        }
        try? write(excluded)
        return answer ?? CommandResult(status: 0, output: "")
    }
}
