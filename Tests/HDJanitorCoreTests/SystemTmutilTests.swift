import Foundation
import Testing
@testable import HDJanitorCore

/// The command that runs as administrator. A script stands in for `sudo`, so nothing here can run the real one.
struct SystemTmutilTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
    }

    /// Writes what it was given beside itself, then answers as the body says.
    private func standIn(_ body: String = "") throws -> SystemTmutil {
        let path = fixture.path("sudo")
        let script = "#!/bin/sh\nfor argument; do printf '%s\\0' \"$argument\"; done > \"$0.arguments\"\nenv > \"$0.environment\"\n\(body)\n"
        try Data(script.utf8).write(to: URL(filePath: path))
        chmod(path, 0o700)
        return SystemTmutil(sudo: URL(filePath: path))
    }

    private func recorded(_ name: String) throws -> Data {
        try Data(contentsOf: fixture.url("sudo." + name))
    }

    @Test func realCommandIsTheSystemsSudo() {
        #expect(SystemTmutil().sudo.path(percentEncoded: false) == "/usr/bin/sudo")
        #expect(SystemTmutil.tmutil == "/usr/bin/tmutil")
    }

    @Test func passwordReachesSudoOnStandardInputAndNowhereElse() async throws {
        let password = "pass word'\"$(touch \(fixture.path("pwned")))\\"
        let paths = ["/a b", "/it's \"quoted\"", "/$(touch \(fixture.path("pwned")))", "/`id`", "/back\\slash", "/; exit 1", "/e\u{301}", "/é", "/🇧🇷"]
        let runner = try standIn("cat > \"$0.input\"")

        let result = await runner.run(["addexclusion", "-p"] + paths, password: password)

        #expect(result == CommandResult(status: 0, output: ""))
        let expected = ["-k", "-S", "-p", "", "--", "/usr/bin/tmutil", "addexclusion", "-p"] + paths
        // Compared as bytes, because Swift finds the two ways to write é equal. Foundation passes the decomposed one on.
        #expect(try recorded("arguments") == Data(expected.map { $0.decomposedStringWithCanonicalMapping + "\0" }.joined().utf8))
        #expect(try recorded("input") == Data((password + "\n").utf8))
        let environment = String(decoding: try recorded("environment"), as: UTF8.self)
        #expect(environment.contains("LC_ALL=C"))
        #expect(environment.contains("pass word") == false)
        #expect(environment.contains("HOME=") == false, "the app's environment is not passed on")
        #expect(FileManager.default.fileExists(atPath: fixture.path("pwned")) == false)
    }

    @Test func removingUsesTheOtherVerb() async throws {
        let runner = try standIn()

        _ = await runner.run(["removeexclusion", "-p", "/a"], password: "secret")

        #expect(try recorded("arguments") == Data("-k\0-S\0-p\0\0--\0/usr/bin/tmutil\0removeexclusion\0-p\0/a\0".utf8))
    }

    @Test(arguments: [
        [], ["addexclusion"], ["addexclusion", "-p"], ["addexclusion", "/a", "/b"], ["addexclusion", "-v", "/a"],
        ["delete", "-p", "/a"], ["disable", "-p", "/a"], ["isexcluded", "-p", "/a"], ["addexclusion", "-p", "relative"],
        ["addexclusion", "-p", "/a", "-v"], ["addexclusion", "-p", "/a\nb"], ["addexclusion", "-p", ""],
    ])
    func anyOtherCommandStartsNoProcess(arguments: [String]) async throws {
        let result = try await standIn().run(arguments, password: "secret")

        #expect(result.status < 0)
        #expect(FileManager.default.fileExists(atPath: fixture.path("sudo.arguments")) == false)
    }

    @Test(arguments: ["", "two\nlines", "return\r"])
    func unusablePasswordStartsNoProcess(password: String) async throws {
        let result = try await standIn().run(["addexclusion", "-p", "/a"], password: password)

        #expect(result.status < 0)
        #expect(FileManager.default.fileExists(atPath: fixture.path("sudo.arguments")) == false)
    }

    @Test func wrongPasswordIsRecognizedFromSudosOwnLines() async throws {
        let runner = try standIn("cat > /dev/null; echo 'Sorry, try again.' >&2; echo 'sudo: 1 incorrect password attempt' >&2; exit 1")

        let result = await runner.run(["addexclusion", "-p", "/a"], password: "wrong")

        #expect(result.status == 1)
        #expect(result.isWrongPassword)
    }

    @Test(arguments: [
        (1, "sudo: 3 incorrect password attempts\n", true),
        (1, "Sorry, try again.\nsudo: no password was provided\n", true),
        (1, "tmutil: addexclusion requires Full Disk Access privileges.\n", false),
        (1, "tmutil: /incorrect password attempt: No such file\n", false),
        (1, "sudo: user is not in the sudoers file.\n", false),
        (0, "Sorry, try again.\n", false),
        (1, "", false),
    ])
    func onlySudosRefusalCountsAsAWrongPassword(status: Int32, output: String, expected: Bool) {
        #expect(CommandResult(status: status, output: output).isWrongPassword == expected)
    }

    @Test func commandThatEndsWithoutReadingThePasswordIsJustAFailure() async throws {
        let result = try await standIn("echo 'tmutil: no' >&2; exit 3").run(["addexclusion", "-p", "/a"], password: "secret")

        #expect(result == CommandResult(status: 3, output: "tmutil: no\n"))
    }
}
