import Foundation
import Testing
@testable import GariCore

struct HelperTrustTests {
    @Test func refusesUntrustedHelperBeforeElevation() async throws {
        // The test executable has no build binding. Even a reachable sibling cannot justify prompting sudo.
        let fixture = try Fixture()
        let sudo = fixture.url("sudo")
        try Data("""
            #!/bin/sh
            printf '%s\\n' "$@" > "$0.arguments"
            IFS= read -r password
            echo "$password" > "$0.input"
            exit 1

            """.utf8).write(to: sudo)
        chmod(fixture.path("sudo"), 0o700)
        let result = await HelperProcess.start(password: "synthetic", sudo: sudo, onExit: {})
        if case .started(let helper) = result { helper.stop(); Issue.record("Unexpected launch") }
        #expect(FileManager.default.fileExists(atPath: fixture.path("sudo.arguments")) == false)
        #expect(FileManager.default.fileExists(atPath: fixture.path("sudo.input")) == false)
    }
}

extension HelperTrustTests {
    private static let script = Data("""
        #!/bin/sh
        echo ready
        IFS= read -r request || exit 1
        echo '{"failed":{"errno":13}}'
        /bin/cat >/dev/null

        """.utf8)
    private static let hash = "47712f654249192f574c66d1d926d433fc87d2bce2fee5377c10139d47d41292"

    @Test(arguments: ["local", "release", "missing", "unreadable", "unsigned", "ad hoc", "damaged", "team", "identifier",
                      "no runtime", "thin", "changed Intel slice", "owner", "group", "world", "ancestor",
                      "ACL", "symlink", "linked", "unsafe mount", "changed binding", "invalid app", "directory link"])
    func helperMustMatchTheRunningBuild(_ condition: String) async throws {
        let fixture = try Fixture()
        let folder = try fixture.folder("app")
        let file = fixture.url("app/GariHelper")
        try Self.script.write(to: file)
        var path = file
        switch condition {
        case "missing": try FileManager.default.removeItem(at: file)
        case "unreadable": chmod(file.path, 0)
        case "damaged": try Data("modified".utf8).write(to: file)
        case "symlink":
            path = fixture.url("symlink")
            try FileManager.default.createSymbolicLink(at: path, withDestinationURL: file)
        case "directory link":
            try FileManager.default.createSymbolicLink(atPath: fixture.path("alias"), withDestinationPath: folder)
            path = fixture.url("alias/GariHelper")
        case "linked": try FileManager.default.linkItem(at: file, to: fixture.url("hardlink"))
        default: break
        }
        let snapshot = Self.evaluate(path, condition)
        if ["local", "release"].contains(condition) {
            #expect(snapshot?.bytes == Self.script)
            #expect(snapshot?.digest == Self.hash)
            return
        }
        #expect(snapshot == nil)
        let sudo = fixture.url("sudo")
        try Data("#!/bin/sh\necho start > \"$0.started\"\nIFS= read -r p; echo \"$p\" > \"$0.input\"\n".utf8).write(to: sudo)
        chmod(fixture.path("sudo"), 0o700)
        let start = await HelperProcess.start(password: "synthetic", sudo: sudo, snapshot: { snapshot }, onExit: {})
        guard case .untrusted = start else { Issue.record("Expected trust refusal"); return }
        #expect(FileManager.default.fileExists(atPath: fixture.path("sudo.started")) == false)
        #expect(FileManager.default.fileExists(atPath: fixture.path("sudo.input")) == false)
    }

    private static func evaluate(_ file: URL, _ defect: String) -> HelperTrust.Snapshot? {
        let arm = String(repeating: "1", count: 40), intel = String(repeating: "2", count: 40)
        let build: HelperTrust.Build? = switch defect {
        case "local": .local(digest: hash)
        case "invalid app": nil
        default: .release(digest: defect == "changed binding" ? String(repeating: "0", count: 64) : hash,
                          team: "ABCDE12345", arm64: arm, x86_64: intel)
        }
        return HelperTrust.evaluate(file: file, build: build, node: { path in
            var item = HelperTrust.Node(uid: 0, mode: 0o40755, hasACL: false, safeMount: true)
            if path == "/private/var/db" {
                switch defect {
                case "owner": item.uid = 501
                case "group": item.mode = 0o40775
                case "world": item.mode = 0o40757
                case "ACL": item.hasACL = true
                case "unsafe mount": item.safeMount = false
                default: break
                }
            } else if defect == "ancestor" { item.mode = 0o120755 }
            return item
        }, slice: { arch in
            if defect == "unsigned" || (defect == "thin" && arch == "arm64") { return nil }
            let team = ["local", "ad hoc"].contains(defect) ? nil : (defect == "team" ? "ZZZZZ12345" : "ABCDE12345")
            return HelperTrust.Slice(identifier: defect == "identifier" ? "work.cleah.Other" : "work.cleah.Gari.helper",
                                     team: team, hardened: defect != "no runtime",
                                     hash: arch == "arm64" || defect == "changed Intel slice" ? arm : intel)
        })
    }

    @Test(.timeLimit(.minutes(1)))
    func replacementCannotBecomeThePrivilegedExecutable() async throws {
        let fixture = try Fixture()
        let sudo = fixture.url("sudo")
        let file = fixture.url("Gari Helper ; $USER")
        try Self.script.write(to: file)
        try fixture.folder("staging")
        // Redirect just the fixed parent into the fixture. Run the actual bootstrap and its stdin protocol.
        try Data(#"""
            #!/bin/sh
            printf '%s' "$4" >&2
            IFS= read -r password
            echo replaced > "$0.replacement"
            /bin/mv "$0.replacement" "${0%/*}/Gari Helper ; \$USER"
            printf '%s\n' "$@" > "$0.arguments"
            printf '%s\n' "$password" > "$0.input"
            shift 5
            script=$(printf '%s' "$4" | /usr/bin/sed "s|/private/var/db|${0%/*}/staging|g")
            exec "$1" "$2" "$3" "$script" "$5" "$6" "$7"

            """#.utf8).write(to: sudo)
        chmod(fixture.path("sudo"), 0o700)
        let (exits, continuation) = AsyncStream<Void>.makeStream()
        let result = await HelperProcess.start(password: "synthetic", sudo: sudo, snapshot: { Self.evaluate(file, "local") },
                                               onExit: { continuation.finish() })
        guard case .started(let helper) = result else { Issue.record("Expected one start"); return }
        defer { helper.stop() }
        #expect(try String(contentsOf: file, encoding: .utf8) == "replaced\n")
        let args = try String(contentsOf: fixture.url("sudo.arguments"), encoding: .utf8)
        #expect(args.contains("Gari Helper ;") == false)
        #expect(args.contains(fixture.root) == false)
        #expect(try String(contentsOf: fixture.url("sudo.input"), encoding: .utf8) == "synthetic\n")
        guard case .failed(let code) = helper.send(.openFiles(excluding: 3)) else { Issue.record("No reply"); return }
        #expect(code == 13)
        helper.stop()
        for await _ in exits {}
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.path("staging")).isEmpty)
    }

    @Test(arguments: ["valid", "truncated", "corrupt", "digest", "unsafe parent"])
    func stagedHelperRequiresExactBytesAndCleansUp(_ condition: String) throws {
        let fixture = try Fixture()
        let parent = condition == "unsafe parent" ? fixture.path("missing") : fixture.root
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        let script = HelperProcess.bootstrap.replacingOccurrences(of: "/private/var/db", with: parent)
        process.arguments = ["-p", "-c", script, "Gari", String(Self.script.count),
                             condition == "digest" ? String(repeating: "0", count: 64) : Self.hash]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        var bytes = Self.script
        if condition == "truncated" { bytes.removeLast() }
        if condition == "corrupt" { bytes[bytes.count - 1] = 32 }
        if condition == "valid" { bytes += Data("request\n".utf8) }
        try input.fileHandleForWriting.write(contentsOf: bytes)
        try input.fileHandleForWriting.close()
        try process.run()
        process.waitUntilExit()
        let response = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(response == (condition == "valid" ? "ready\n{\"failed\":{\"errno\":13}}\n" : ""))
        #expect((process.terminationStatus == 0) == (condition == "valid"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root).isEmpty)
    }
}
