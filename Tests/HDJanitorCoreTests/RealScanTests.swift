import Foundation
import os
import Testing
@testable import HDJanitorCore

// These read the real disk, so they run only on request:
//   HDJANITOR_BENCH=<folder> scripts/test.sh --filter RealScanTests
//   HDJANITOR_REAL_SCAN=quick|home|disk|<folder> scripts/test.sh --filter RealScanTests
//   HDJANITOR_IN_USE=1 with the line above also prints what is left off the list as in use
//   HDJANITOR_ORPHANS=1 with the scan also prints listed and running orphan jobs
//   HDJANITOR_TIME_MACHINE=1 scripts/test.sh --filter RealScanTests
private let environment = ProcessInfo.processInfo.environment

@Suite(.serialized)
struct RealScanTests {
    /// Timed with a clock that stops while the Mac sleeps, so a nap during a long run does not count.
    private func seconds(_ work: () async throws -> Void) async rethrows -> Double {
        let start = SuspendingClock.now
        try await work()
        let elapsed = (SuspendingClock.now - start).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    @Test(.enabled(if: environment["HDJANITOR_BENCH"] != nil))
    func walkIsFasterThanDu() async throws {
        let path = realPath(NSString(string: environment["HDJANITOR_BENCH"] ?? "~").expandingTildeInPath)
        var parallel = Subtree()
        var serial = Subtree()
        let parallelTime = await seconds { parallel = await walk(path, modified: 0, rules: WalkRules()) }
        var serialRules = WalkRules()
        serialRules.parallel = false
        let serialTime = await seconds { serial = await walk(path, modified: 0, rules: serialRules) }

        var kilobytes: Int64 = 0
        let duTime = await seconds {
            let du = Process()
            du.executableURL = URL(filePath: "/usr/bin/du")
            du.arguments = ["-skx", path]
            let output = Pipe()
            du.standardOutput = output
            du.standardError = FileHandle.nullDevice
            try? du.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            du.waitUntilExit()
            kilobytes = Int64(text.prefix { $0.isNumber }) ?? -1
        }
        print("""
            BENCH \(path)
              parallel walk \(String(format: "%.2f", parallelTime)) s   \(parallel.size / 1024) KB
              serial walk   \(String(format: "%.2f", serialTime)) s   \(serial.size / 1024) KB
              du -skx       \(String(format: "%.2f", duTime)) s   \(kilobytes) KB
            """)
        #expect(parallelTime < duTime)
    }

    @Test(.enabled(if: environment["HDJANITOR_REAL_SCAN"] != nil))
    func realScan() async throws {
        var options = ScanOptions()
        switch environment["HDJANITOR_REAL_SCAN"] {
        case "home": options.scope = .home
        case "disk": options.scope = .entireDisk
        case let folder? where folder.hasPrefix("/"): options.scope = .folders([URL(filePath: folder)])
        default: options.scope = .quick
        }
        if let days = environment["HDJANITOR_DAYS"].flatMap(Int.init) { options.unusedAfterDays = days }
        let home = URL.homeDirectory
        var result = ScanResult()
        var timings: [String] = []
        let trial = environment["HDJANITOR_ORPHANS"] != nil
        let jobs = OSAllocatedUnfairLock(initialState: [(item: LaunchItem, running: Bool)]())
        var scanner = DiskScanner()
        if trial {
            var detector = LeftoverDetector()
            detector.observeOrphan = { item, running in jobs.withLock { $0.append((item, running)) } }
            scanner = DiskScanner(detectors: scanner.detectors.map { $0.id == detector.id ? detector : $0 })
        }
        let time = try await seconds {
            let start = SuspendingClock.now
            for await event in try scanner.scan(options) {
                switch event {
                case .finding(let finding): result.findings.append(finding)
                case .note(let note): result.notes.append(note)
                case .finished(let detector): timings.append("\(detector) \(SuspendingClock.now - start)")
                default: break
                }
            }
        }
        let findings = result.findings.largestFirst()

        print("REAL SCAN \(options.scope): \(findings.count) findings, \(result.notes.count) notes, \(String(format: "%.1f", time)) s  [\(timings.joined(separator: ", "))]")
        if trial {
            let candidates = jobs.withLock { $0.sorted { $0.item.path < $1.item.path } }
            let noSnapshot = result.notes.contains { $0.location.path == "/usr/sbin/lsof" }
            #expect(!noSnapshot, "The orphan trial needs an open-file snapshot")
            print("ORPHANS: \(candidates.count) candidates, \(findings.filter { $0.details != nil }.count) possible-malware launch items")
            for (item, running) in candidates {
                let finding = findings.first { $0.items.contains { $0.path == item.path } }
                let state = finding?.category.rawValue ?? (running ? "running, kept" : "kept")
                let reason = finding?.reason ?? (running ? "Program in use" : "Not eligible for removal")
                let path = displayPath(URL(filePath: item.path))
                let program = displayPath(URL(filePath: item.arguments[0]))
                print("ORPHAN [\(state)] \(path) | \(sanitized(item.associatedIDs.joined(separator: ", "))) | \(program) | \(reason)")
            }
        }
        for finding in findings.prefix(25) {
            print(String(format: "  %10d KB  %@  %@  %@%@  %@", finding.size / 1024, finding.category.rawValue,
                         finding.risk.rawValue, finding.needsAdmin ? "[admin] " : "",
                         displayPath(finding.location, home: home), finding.reason))
        }
        for note in result.notes.prefix(8) { print("  note: \(displayPath(note.location, home: home)): \(note.reason)") }
        if environment["HDJANITOR_IN_USE"] != nil {
            // Without a list of open files, everything is listed.
            let everything = try await DiskScanner(openFiles: { nil }).run(options).findings.largestFirst()
            let listed = Set(findings.flatMap(\.items).map(\.path))
            let hidden = everything.filter { !$0.items.allSatisfy { listed.contains($0.path) } }
            print("IN USE: \(hidden.count) of \(everything.count) findings are left off, or lose items, \(hidden.reduce(0) { $0 + $1.size } / 1024) KB")
            for finding in hidden.prefix(40) {
                print(String(format: "  %10d KB  %@  %@", finding.size / 1024, finding.category.rawValue, displayPath(finding.location, home: home)))
            }
        }

        let paths = findings.flatMap(\.items).map(\.path)
        #expect(paths.contains { $0.hasPrefix("/System/") || $0.hasPrefix("/Volumes/") } == false)
        #expect(Set(findings.map(\.id)).count == findings.count, "every finding has its own identity")
        let items = Set(paths)
        #expect(items.count == paths.count, "no item is listed twice")
        // A file flagged in a tool cache lies inside that cache's own finding.
        let flagged = Set(findings.filter { $0.category == .malware }.flatMap(\.items).map(\.path))
        let nested = paths.filter { !flagged.contains($0) }.filter { path in
            sequence(first: split(path).parent) { $0 == "/" ? nil : split($0).parent }.contains(where: items.contains)
        }
        #expect(nested.isEmpty, "no item lies inside another")
        let kept = findings.filter { $0.category == .duplicate }.flatMap(\.related).map { $0.path(percentEncoded: false) }
        #expect(kept.allSatisfy { path in sequence(first: path) { $0 == "/" ? nil : split($0).parent }.allSatisfy { !items.contains($0) } },
                "a kept copy lies in no finding")
        let homePath = realPath(home.path(percentEncoded: false))
        let elsewhere = (paths + result.notes.map { $0.location.path(percentEncoded: false) }).filter {
            $0.hasPrefix("/Users/") && !isInside($0, homePath) && !isInside($0, "/Users/Shared")
        }
        #expect(elsewhere.allSatisfy { split($0).parent == "/Users" }, "another user's home is noted and never entered")
        if options.scope == .entireDisk {
            #expect(paths.contains { !$0.hasPrefix(home.path(percentEncoded: false)) })
            #expect(result.notes.isEmpty == false)
        }
    }

    /// Reads statuses only. Nothing is excluded or included.
    @Test(.enabled(if: environment["HDJANITOR_TIME_MACHINE"] != nil))
    func timeMachineStatusesAgreeWithTheScript() async throws {
        let script = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../reference/exclude-time-machine-cache.sh")
        let report = await runProcess(URL(filePath: "/bin/zsh"), [script.path(percentEncoded: false), "--check"])
        var expected: [String: BackupStatus] = [:]
        for line in report.output.split(separator: "\n") {
            let path = String(line.drop { $0 != "/" })
            expected[path] = line.hasPrefix("[Excluded]") ? .excluded : line.hasPrefix("[Included]") ? .included : .unknown
        }
        try #require(expected.count > 10)

        let timeMachine = TimeMachine()
        let statuses = await timeMachine.statuses(of: Array(expected.keys))
        #expect(statuses == expected)

        let suggestions = await timeMachine.suggestions(excluded: [])
        #expect(suggestions.allSatisfy { expected[$0.key] == nil || expected[$0.key] == $0.value })
        print("TIME MACHINE \(expected.count) statuses agree: \(Dictionary(grouping: expected.values, by: \.self).mapValues(\.count))")
        for (path, status) in suggestions { print("  suggested: \(displayPath(URL(filePath: path))) \(status)") }
        do {
            print("  excluded by path: \(try timeMachine.excluded().count)")
        } catch {
            print("  the exclude list: \(error)")
        }
    }
}
