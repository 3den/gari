import Foundation
import Testing
@testable import HDJanitorCore

struct OpenFilesTests {
    /// Two processes as `lsof -F0pcfDin` prints them. The second is this one.
    private let output = [
        "p100", "cTextEdit", "\nfcwd", "D0x1000011", "i2", "n/",
        "\nftxt", "D0x1000011", "i501", "n/Applications/TextEdit.app/Contents/MacOS/TextEdit",
        "\nf3", "D0x1000011", "i77", "n/Users/me/Notes/Café.txt",
        "\nf4", "n->0x1234",
        "\np200", "cHD Janitor", "\nf5", "D0x1000011", "i88", "n/Users/me/own.txt", "\n",
    ].joined(separator: "\0")

    private func item(_ path: String, inode: UInt64 = 1) -> FindingItem {
        FindingItem(url: URL(filePath: path), fingerprint: Fingerprint(device: 0x1000011, inode: inode, size: 0, modified: 0))
    }

    @Test func openFileItsFoldersAndARunningAppAreInUse() throws {
        let open = try #require(OpenFiles(lsof: CommandResult(status: 0, output: output), ownProcess: 200))

        #expect(open.uses(item("/Users/me/Notes/Café.txt")))
        #expect(open.uses(item("/Users/me/Notes")))
        #expect(open.uses(item("/Applications/TextEdit.app")))
        // The volume ignores case and how an accent is composed.
        #expect(open.uses(item("/users/ME/notes/Cafe\u{301}.txt")))
        #expect(open.uses(item("/elsewhere/renamed.txt", inode: 77)))
    }

    @Test func whatIsNotOpenIsNotInUse() throws {
        let open = try #require(OpenFiles(lsof: CommandResult(status: 0, output: output), ownProcess: 200))

        #expect(!open.uses(item("/Users/me/Note")))
        #expect(!open.uses(item("/Users/me/Notes/Other.txt")))
        #expect(!open.uses(item("/Applications/TextEdit.app.zip")))
        // What this process has open does not count.
        #expect(!open.uses(item("/Users/me/own.txt", inode: 88)))
    }

    @Test func incompleteAnswerIsNoAnswer() {
        var failed = CommandResult(status: 1, output: output)
        #expect(OpenFiles(lsof: failed) == nil)
        failed = CommandResult(status: 0, output: output)
        failed.errors = "lsof: WARNING: can't stat() nfs file system /net\n"
        #expect(OpenFiles(lsof: failed) == nil)
        #expect(OpenFiles(lsof: CommandResult(status: 0, output: "lsof: no such option")) == nil)
        #expect(OpenFiles(lsof: CommandResult(status: 0, output: "")) == nil)
        #expect(OpenFiles(lsof: CommandResult(status: 0, output: "p100\0cidle\0\n")) == nil)
    }

    @Test func snapshotOfThisMacSeesARunningProgram() async throws {
        let sleeper = Process()
        sleeper.executableURL = URL(filePath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate() }

        let open = try #require(await OpenFiles.snapshot())

        #expect(open.uses(item("/bin/sleep")))
        #expect(!open.uses(item("/no/such/place")))
    }

    @Test func commandThatRunsTooLongIsEnded() async {
        let result = await runProcess(URL(filePath: "/bin/sleep"), ["30"], limit: 0.2)

        #expect(result.status != 0)
    }
}
