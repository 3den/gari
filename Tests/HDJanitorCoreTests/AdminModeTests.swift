import Foundation
import Testing
@testable import HDJanitor
@testable import HDJanitorCore

/// Admin mode, driven the way the toolbar button and its sheet drive it. A script stands in for `sudo` and the helper,
/// so nothing here runs the real `sudo` or anything as root.
@MainActor
struct AdminModeTests {
    let fixture: Fixture
    let defaults: UserDefaults
    let trash: FakeTrash

    init() throws {
        fixture = try Fixture()
        trash = FakeTrash(folder: fixture.path("Trash"))
        defaults = try #require(UserDefaults(suiteName: fixture.path("settings")))
    }

    /// Records each start, its arguments, its environment, and everything it reads. It takes `secret` and answers every
    /// request with a failure, and turns any other password down in `sudo`'s own words.
    private var standIn: URL {
        get throws {
            let path = fixture.path("sudo")
            let script = """
                #!/bin/sh
                for argument; do printf '%s\\0' "$argument"; done >> "$0.arguments"
                echo start >> "$0.starts"
                env > "$0.environment"
                echo $$ > "$0.pid"
                IFS= read -r password
                printf '%s\\n' "$password" >> "$0.input"
                if [ "$password" != secret ]; then
                  echo 'Sorry, try again.' >&2
                  IFS= read -r again
                  echo 'sudo: 1 incorrect password attempt' >&2
                  exit 1
                fi
                echo ready
                while IFS= read -r request; do
                  printf '%s\\n' "$request" >> "$0.input"
                  echo '{"failed":{"errno":13}}'
                done
                echo ended > "$0.ended"

                """
            try Data(script.utf8).write(to: URL(filePath: path))
            chmod(path, 0o700)
            return URL(filePath: path)
        }
    }

    private var helperPath: String { "/Applications/HD Janitor.app/Contents/MacOS/HDJanitorHelper" }

    private func model(_ detectors: [any Detector] = []) throws -> ScanModel {
        let sudo = try standIn
        let helper = URL(filePath: helperPath)
        return ScanModel(
            scanner: fixture.scanner(detectors), mover: TrashMover(trash: trash, home: fixture.url(""), app: nil, openFiles: { OpenFiles() }),
            defaults: defaults,
            startHelper: { password, onExit in await HelperProcess.start(password: password, sudo: sudo, helper: helper, onExit: onExit) })
    }

    private func recorded(_ name: String) -> String? {
        (try? Data(contentsOf: fixture.url("sudo." + name))).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test(.timeLimit(.minutes(1)))
    func adminModeStartsAfterOnePasswordAndEndsOnLeave() async throws {
        let locked = finding(fixture.path("locked"), size: 1)
        var adminFinding = locked
        adminFinding.needsAdmin = true
        let model = try model([AdminFixedDetector(findings: [adminFinding, finding(fixture.path("open"), size: 1)])])
        model.scan()
        await model.task?.value
        #expect(model.isAdmin == false)

        model.showAdminSheet()
        #expect(model.isShowingAdminSheet)
        model.enterAdmin(password: "secret")
        await model.adminTask?.value

        #expect(model.isAdmin)
        #expect(model.isShowingAdminSheet == false)
        #expect(recorded("starts") == "start\n")

        model.showAdminSheet()
        model.closeAdminSheet()
        #expect(model.isAdmin, "Close keeps admin mode")

        model[isChecked: adminFinding.id] = true
        model[isChecked: "stub:" + fixture.path("open")] = true
        #expect(model.checked.count == 2)
        model.showAdminSheet()
        model.leaveAdmin()

        #expect(model.isAdmin == false)
        #expect(model.isShowingAdminSheet == false)
        #expect(model.checked == ["stub:" + fixture.path("open")], "checks on findings that need administrator rights are cleared")
        try await wait { self.recorded("ended") != nil }

        // The helper can end on its own.
        model.enterAdmin(password: "secret")
        await model.adminTask?.value
        #expect(model.isAdmin)
        let pid = try #require(recorded("pid").flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        kill(pid, SIGTERM)
        try await wait { model.isAdmin == false }

        // Nothing is remembered across launches.
        model.enterAdmin(password: "secret")
        await model.adminTask?.value
        #expect(model.isAdmin)
        let reopened = try self.model()
        #expect(reopened.isAdmin == false)
        #expect(reopened.isShowingAdminSheet == false)
        model.leaveAdmin()
    }

    @Test(.timeLimit(.minutes(1)))
    func wrongEmptyOrCancelledPasswordKeepsStandardMode() async throws {
        let model = try model()

        model.showAdminSheet()
        model.enterAdmin(password: "wrong")
        await model.adminTask?.value
        #expect(model.isAdmin == false)
        #expect(model.isShowingAdminSheet, "the sheet stays open")
        #expect(model.isWrongAdminPassword)

        try FileManager.default.removeItem(at: fixture.url("sudo.starts"))
        for password in ["", "two\nlines"] {
            model.enterAdmin(password: password)
            await model.adminTask?.value
            #expect(model.isAdmin == false)
        }
        #expect(recorded("starts") == nil, "no process starts")

        model.closeAdminSheet()
        #expect(model.isShowingAdminSheet == false)
        #expect(model.isAdmin == false)
        #expect(recorded("starts") == nil)

        // The button is disabled while a scan runs.
        let scanning = try self.model([EndlessDetector()])
        scanning.scan()
        #expect(scanning.canChangeAdminMode == false)
        scanning.showAdminSheet()
        #expect(scanning.isShowingAdminSheet == false)
        scanning.cancel()
        await scanning.task?.value
        #expect(scanning.canChangeAdminMode)
    }

    @Test(.timeLimit(.minutes(1)))
    func passwordReachesOnlySudosStandardInputOnce() async throws {
        try fixture.file("x/locked/old.bin")
        chmod(fixture.path("x/locked"), 0)
        let file = try fixture.file("x/admin.bin")
        var item = FindingItem(url: URL(filePath: file), fingerprint: Fingerprint(device: 0, inode: 0, size: 0, modified: 0))
        var info = stat()
        lstat(file, &info)
        item.fingerprint = Fingerprint(file: info)
        let admin = Finding(id: "stub:" + file, category: .unusedFile, items: [item], size: item.fingerprint.size, risk: .safe,
                            reason: "", detector: "fixed", needsAdmin: true)
        let model = try model([AdminFixedDetector(findings: [admin]), UnusedItemDetector(junkFolders: [], cacheLocations: [])])

        model.enterAdmin(password: "secret")
        await model.adminTask?.value
        #expect(model.isAdmin)
        model.scope = .folders
        model.folders = [fixture.url("x")]
        model.scan()
        await model.task?.value
        model[isChecked: admin.id] = true
        model.askToMove()
        model.confirmMove()
        await model.moveTask?.value

        #expect(recorded("starts") == "start\n", "no second command")
        let expected = ["-k", "-S", "-p", "", "--", helperPath]
        #expect(recorded("arguments") == expected.map { $0 + "\0" }.joined())
        let input = try #require(recorded("input")).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(input.first == "secret")
        #expect(input.dropFirst().filter { $0.contains("secret") }.isEmpty, "no second password")
        #expect(input.count > 3, "the helper's requests follow on the same input")
        let environment = try #require(recorded("environment"))
        #expect(environment.contains("LC_ALL=C"))
        #expect(environment.contains("HOME=") == false, "the app's environment is not passed on")
        #expect(environment.contains("secret") == false)
        model.leaveAdmin()
    }
}

/// Reports what it is given.
struct AdminFixedDetector: Detector {
    let id = "fixed"
    let title = "Fixed"
    let findings: [Finding]

    func scan(_ context: ScanContext) async {
        for finding in findings { context.report(finding) }
    }
}
