import Foundation
import Testing
@testable import HDJanitorCore

/// Moves in a fixture home, with a stand-in for the Trash and for the list of open files.
struct TrashMoverTests {
    let fixture: Fixture
    let trash: FakeTrash

    init() throws {
        fixture = try Fixture()
        trash = FakeTrash(folder: fixture.path("Trash"))
        try fixture.folder("home")
        try fixture.app("Apps/Janitor.app", id: "work.cleah.HDJanitor")
    }

    private func mover(open: OpenFiles? = OpenFiles()) -> TrashMover {
        TrashMover(trash: trash, home: fixture.url("home"), app: fixture.url("Apps/Janitor.app"), openFiles: { open })
    }

    /// The item as a scan would list it now.
    private func item(_ path: String) async throws -> FindingItem {
        var rules = WalkRules()
        rules.skip = { _, flags in ProtectedLocations.isRestricted(flags) }
        return FindingItem(url: URL(filePath: path), fingerprint: try #require(await measure(path, rules: rules)).fingerprint)
    }

    private func finding(_ paths: String..., category: FindingCategory = .cache, related: [String] = []) async throws -> Finding {
        var items: [FindingItem] = []
        for path in paths { items.append(try await item(path)) }
        return Finding(id: "test:" + paths[0], category: category, items: items, related: related.map { URL(filePath: $0) },
                       size: items.reduce(0) { $0 + $1.fingerprint.size }, risk: .safe, reason: "", detector: "test", needsAdmin: false)
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    @Test func unchangedFileAndFolderGoToTheTrash() async throws {
        let file = try fixture.file("home/old.bin")
        let blob = try fixture.file("home/cache/a/blob.bin")
        let folder = fixture.path("home/cache")
        let size = Fixture.allocated(file) + Fixture.allocated(blob)

        let results = await mover().move([try await finding(file), try await finding(folder)])

        #expect(results.map(\.outcome) == [.moved, .moved])
        #expect(Set(trash.moved) == [file, folder])
        #expect(!exists(file) && !exists(folder))
        #expect(results.moved.map(\.path) == [folder, file])
        #expect(results.movedSize == size)
    }

    @Test func fileChangedSinceTheScanStays() async throws {
        let file = try fixture.file("home/old.bin")
        let finding = try await finding(file)
        try Data(repeating: 1, count: 9000).write(to: URL(filePath: file))

        let results = await mover().move([finding])

        #expect(results.map(\.outcome) == [.skipped(.changed)])
        #expect(exists(file) && trash.moved.isEmpty)
    }

    @Test func folderWithAChangeInsideStays() async throws {
        try fixture.file("home/cache/a/blob.bin")
        let folder = fixture.path("home/cache")
        let finding = try await finding(folder)
        try fixture.file("home/cache/a/new.bin")

        let results = await mover().move([finding])

        #expect(results.map(\.outcome) == [.skipped(.changed)])
        #expect(exists(folder))
    }

    @Test func itemThatIsGoneCountsAsChanged() async throws {
        let file = try fixture.file("home/old.bin")
        let finding = try await finding(file)
        try FileManager.default.removeItem(atPath: file)

        #expect(await mover().move([finding]).map(\.outcome) == [.skipped(.changed)])
    }

    @Test func itemReplacedByALinkStays() async throws {
        let file = try fixture.file("home/old.bin")
        let target = try fixture.file("home/precious.bin")
        let finding = try await finding(file)
        try FileManager.default.removeItem(atPath: file)
        try FileManager.default.createSymbolicLink(atPath: file, withDestinationPath: target)

        let results = await mover().move([finding])

        #expect(results.map(\.outcome) == [.skipped(.symbolicLink)])
        #expect(exists(target) && trash.moved.isEmpty)
    }

    @Test func itemBehindALinkStays() async throws {
        let file = try fixture.file("home/real/old.bin")
        let finding = try await finding(file)
        try FileManager.default.moveItem(atPath: fixture.path("home/real"), toPath: fixture.path("home/elsewhere"))
        try FileManager.default.createSymbolicLink(atPath: fixture.path("home/real"), withDestinationPath: fixture.path("home/elsewhere"))

        let results = await mover().move([finding])

        #expect(results.map(\.outcome) == [.skipped(.symbolicLink)])
        #expect(exists(fixture.path("home/elsewhere/old.bin")))
    }

    @Test func openFileAndFolderWithAnOpenFileStay() async throws {
        let file = try fixture.file("home/old.bin")
        let inside = try fixture.file("home/cache/a/blob.bin")
        let folder = fixture.path("home/cache")
        let findings = [try await finding(folder), try await finding(file)]

        let results = await mover(open: OpenFiles(paths: [file, inside])).move(findings)

        #expect(results.map(\.outcome) == [.skipped(.inUse), .skipped(.inUse)])
        #expect(trash.moved.isEmpty)
    }

    @Test func fileOpenUnderAnotherNameStays() async throws {
        let file = try fixture.file("home/old.bin")
        let item = try await item(file)
        let open = OpenFiles(files: [.init(device: item.fingerprint.device, inode: item.fingerprint.inode)])

        #expect(await mover(open: open).move([try await finding(file)]).map(\.outcome) == [.skipped(.inUse)])
    }

    @Test func unreadableListOfOpenFilesMovesNothing() async throws {
        let file = try fixture.file("home/old.bin")
        try fixture.file("home/cache/blob.bin")
        let findings = [try await finding(file), try await finding(fixture.path("home/cache"))]

        let results = await mover(open: nil).move(findings)

        #expect(results.map(\.outcome) == [.skipped(.unverified), .skipped(.unverified)])
        #expect(trash.moved.isEmpty)
    }

    @Test(arguments: ["/", "home", "home/Library", "home/Documents", "Apps/Janitor.app", "Apps/Janitor.app/Contents", "Apps", ""])
    func protectedLocationIsRefused(relative: String) async throws {
        try fixture.folder("home/Library")
        try fixture.folder("home/Documents")
        let path = relative == "/" ? "/" : fixture.path(relative)
        let item = FindingItem(url: URL(filePath: path), fingerprint: Fingerprint(device: 0, inode: 0, size: 0, modified: 0))
        let finding = Finding(id: "test", category: .unusedFolder, items: [item], size: 0, risk: .review, reason: "",
                              detector: "test", needsAdmin: false)

        #expect(await mover().move([finding]).map(\.outcome) == [.skipped(.protected)])
        #expect(trash.moved.isEmpty)
    }

    @Test func folderThatCannotBeReadInFullStays() async throws {
        try fixture.file("home/cache/open/blob.bin")
        try fixture.file("home/cache/closed/blob.bin")
        chmod(fixture.path("home/cache/closed"), 0)
        let folder = fixture.path("home/cache")

        let results = await mover().move([try await finding(folder)])

        #expect(results.map(\.outcome) == [.skipped(.unreadable)])
        #expect(exists(folder))
    }

    @Test func duplicateGoesOnlyWhileAKeptCopyHasItsContent() async throws {
        let kept = try fixture.file("home/a/kept.bin", bytes: 300_000)
        let first = try fixture.file("home/b/copy.bin", bytes: 300_000)
        let second = try fixture.file("home/c/copy.bin", bytes: 300_000)
        let third = try fixture.file("home/d/copy.bin", bytes: 300_000)
        let duplicates = try await finding(first, second, third, category: .duplicate, related: [kept])
        let mover = mover()

        #expect(await mover.move([duplicates.without([URL(filePath: second), URL(filePath: third)])!]).map(\.outcome) == [.moved])

        // Same size, other bytes.
        try Data(repeating: 1, count: 300_000).write(to: URL(filePath: kept))
        #expect(await mover.move([duplicates.without([URL(filePath: first), URL(filePath: third)])!]).map(\.outcome)
            == [.skipped(.keptCopyChanged)])

        try FileManager.default.removeItem(atPath: kept)
        #expect(await mover.move([duplicates.without([URL(filePath: first), URL(filePath: second)])!]).map(\.outcome)
            == [.skipped(.keptCopyChanged)])
        #expect(exists(second) && exists(third))
    }

    @Test func malwareInsideACacheMovedInTheSameBatchIsReportedWithIt() async throws {
        let script = try fixture.file("home/cache/pkg/install.sh")
        let cache = fixture.path("home/cache")
        let findings = [try await finding(script, category: .malware), try await finding(cache)]

        let results = await mover().move(findings)

        #expect(results.map(\.item.path) == [cache, script])
        #expect(results.map(\.outcome) == [.moved, .movedWith(URL(filePath: cache))])
        #expect(trash.moved == [cache])
        #expect(results.movedSize == findings[1].size)
    }

    @Test func malwareInsideACacheThatStaysIsMovedOnItsOwn() async throws {
        let script = try fixture.file("home/cache/pkg/install.sh")
        let other = try fixture.file("home/cache/pkg/data.bin")
        let findings = [try await finding(script, category: .malware), try await finding(fixture.path("home/cache"))]

        let results = await mover(open: OpenFiles(paths: [other])).move(findings)

        #expect(results.map(\.outcome) == [.skipped(.inUse), .moved])
        #expect(trash.moved == [script])
    }

    @Test(arguments: [(FakeTrash.Failure.broken, false), (.denied, true)])
    func failingTrashLeavesTheItemInPlace(failure: FakeTrash.Failure, isDenied: Bool) async throws {
        let file = try fixture.file("home/old.bin")
        trash.fail(failure)

        let results = await mover().move([try await finding(file)])

        if isDenied {
            #expect(results.map(\.outcome) == [.skipped(.noPermission)])
        } else if case .skipped(.failed(let message)) = try #require(results.first).outcome {
            #expect(!message.isEmpty)
        } else {
            Issue.record("the failure was not reported: \(results)")
        }
        #expect(exists(file) && trash.moved.isEmpty)
    }

    @Test func mixedBatchReportsEachItem() async throws {
        let moved = try fixture.file("home/a.bin")
        let changed = try fixture.file("home/b.bin")
        let open = try fixture.file("home/c.bin")
        let group = try await finding(moved, changed, open, category: .unusedFile)
        try Data(repeating: 1, count: 9000).write(to: URL(filePath: changed))

        let results = await mover(open: OpenFiles(paths: [open])).move([group])

        #expect(results.map(\.finding) == [group.id, group.id, group.id])
        #expect(results.map(\.outcome) == [.moved, .skipped(.changed), .skipped(.inUse)])
        #expect(trash.moved == [moved])
        let rest = try #require(group.without(results.moved.map(\.url)))
        #expect(rest.items.map(\.path) == [changed, open])
        #expect(rest.size == group.items.dropFirst().reduce(0) { $0 + $1.fingerprint.size })
    }

    @Test func cancellingStopsAfterTheCurrentItem() async throws {
        try fixture.file("home/a/deep/blob.bin")
        let second = try fixture.file("home/b.bin")
        let findings = [try await finding(fixture.path("home/a")), try await finding(second)]
        // The list of open files is read once the first item is under way, so the cancellation lands in the middle of it.
        let mover = TrashMover(trash: trash, home: fixture.url("home"), app: nil, openFiles: {
            withUnsafeCurrentTask { $0?.cancel() }
            return OpenFiles()
        })

        let results = await mover.move(findings)

        #expect(results.map(\.outcome) == [.moved, .skipped(.cancelled)])
        #expect(trash.moved == [fixture.path("home/a")])
        #expect(exists(second))
    }

    @Test func itemThatALaunchItemNamesStays() async throws {
        let tool = try fixture.file("home/tools/bin/helper")
        let folder = fixture.path("home/tools")
        try fixture.plist("home/Library/LaunchAgents/com.example.agent.plist", ["ProgramArguments": [tool, "--quiet"]])

        let results = await mover().move([try await finding(folder), try await finding(tool)])

        #expect(results.map(\.outcome) == [.skipped(.launchItem), .skipped(.launchItem)])
        #expect(trash.moved.isEmpty)
    }

    @Test func launchItemOfTheSameFindingDoesNotHoldItBack() async throws {
        let data = try fixture.file("home/Library/Application Support/com.example.gone/settings.json")
        let agent = try fixture.plist("home/Library/LaunchAgents/com.example.gone.plist",
                                      ["ProgramArguments": ["/Applications/Gone.app/Contents/MacOS/Gone", data]])
        let leftover = try await finding(split(data).parent, agent, category: .leftover)

        let results = await mover().move([leftover])

        #expect(results.map(\.outcome) == [.moved, .moved])
    }

    @Test(arguments: [false, true])
    func whatGoesWithAnAppMovesAfterItAndOnlyWithIt(appChanged: Bool) async throws {
        // The data's path sorts before the app's.
        let data = split(try fixture.file("A/com.example.old/data.bin")).parent
        let app = fixture.path("Apps/Old.app")
        try fixture.app("Apps/Old.app", id: "com.example.old")
        let finding = try await finding(app, data, category: .unusedApp)
        if appChanged { try fixture.file("Apps/Old.app/Contents/new.bin") }

        let results = await mover().move([finding])

        #expect(results.map(\.item.path) == [app, data])
        #expect(results.map(\.outcome) == (appChanged ? [.skipped(.changed), .skipped(.appStayed)] : [.moved, .moved]))
        #expect(trash.moved == (appChanged ? [] : [app, data]))
    }

    @Test func whatAnAppLeftBehindIsALeftover() async throws {
        let data = try fixture.file("home/Library/Preferences/com.example.old.plist")
        try fixture.app("Apps/Old.app", id: "com.example.old")
        let finding = try await finding(fixture.path("Apps/Old.app"), data, category: .unusedApp)

        let withoutData = try #require(finding.without([URL(filePath: data)]))
        let withoutApp = try #require(finding.without([fixture.url("Apps/Old.app")]))

        #expect(withoutData.category == .unusedApp)
        #expect(withoutApp.category == .leftover)
        #expect(withoutApp.reason == "Data of an app that was moved to the Trash")
        #expect(await mover().move([withoutApp]).map(\.outcome) == [.moved])
    }

    // MARK: Admin mode

    private func needingAdmin(_ paths: String...) async throws -> Finding {
        var items: [FindingItem] = []
        for path in paths { items.append(try await item(path)) }
        return Finding(id: "admin:" + paths[0], category: .unusedFolder, items: items, size: 1, risk: .caution, reason: "",
                       detector: "test", needsAdmin: true)
    }

    @Test func adminMoveGoesToTheOwnersTrashWithoutOverwriting() async throws {
        try fixture.file("home/.Trash/RootOwned", bytes: 7)
        try fixture.file("Library/Application Support/RootOwned/data.bin")
        let rootOwned = fixture.path("Library/Application Support/RootOwned")
        let owners = split(try fixture.file("home/Library/Caches/com.example/blob.bin")).parent
        let findings = [try await needingAdmin(rootOwned), try await finding(owners)]
        chmod(fixture.path("Library/Application Support"), 0o555)
        let helper = FakeHelper(home: fixture.path("home"), locked: [fixture.path("Library/Application Support")])

        let results = await mover().move(findings, helper: helper)

        #expect(results.map(\.outcome) == [.moved, .moved])
        #expect(exists(rootOwned) == false && exists(owners) == false)
        #expect(exists(fixture.path("home/.Trash/RootOwned 2/data.bin")), "moved under another name")
        #expect(try Data(contentsOf: fixture.url("home/.Trash/RootOwned")) == Data(repeating: 0x5a, count: 7), "nothing is overwritten")
        #expect(trash.moved == [owners], "the owner's item moves as the owner, through the Trash that keeps Put Back")
    }

    @Test func movingAsAdministratorKeepsEveryStep() async throws {
        let users = fixture.path("Users")
        let me = try fixture.folder("Users/me")
        try fixture.folder("Users/me/.Trash")
        var protected = ProtectedLocations.standard(home: me)
        protected.enteredOnlyFor[users] = ["me", "Shared"]
        protected.homesFolder = users
        let unchanged = try fixture.file("Library/Admin/unchanged.bin")
        let changed = try fixture.file("Library/Admin/changed.bin")
        let linked = try fixture.file("Library/Admin/linked.bin")
        let precious = try fixture.file("Library/precious.bin")
        let ownerOpen = try fixture.file("Library/Admin/owner-open.bin")
        let rootOpen = try fixture.file("Library/Admin/root-open.bin")
        let spotify = split(try fixture.file("Users/alex/Library/Caches/com.spotify.client/data.bin")).parent
        let report = try fixture.file("Users/alex/Documents/old-report.pdf")
        var findings: [Finding] = []
        for path in [unchanged, changed, linked, ownerOpen, rootOpen, spotify, report] { findings.append(try await needingAdmin(path)) }
        let library = FindingItem(url: URL(filePath: "/Library"), fingerprint: Fingerprint(device: 0, inode: 0, size: 0, modified: 0))
        findings.append(Finding(id: "admin:/Library", category: .unusedFolder, items: [library], size: 0, risk: .caution, reason: "",
                                detector: "test", needsAdmin: true))
        try Data(repeating: 1, count: 9000).write(to: URL(filePath: changed))
        try FileManager.default.removeItem(atPath: linked)
        try FileManager.default.createSymbolicLink(atPath: linked, withDestinationPath: precious)
        chmod(fixture.path("Library/Admin"), 0o555)
        chmod(fixture.path("Users/alex"), 0)
        let helper = FakeHelper(home: me, protected: protected, locked: [fixture.path("Library/Admin"), fixture.path("Users/alex")],
                                open: OpenFiles(paths: [ownerOpen, rootOpen]))
        let mover = TrashMover(trash: trash, home: URL(filePath: me), app: nil, protected: protected,
                               openFiles: { OpenFiles(paths: [ownerOpen]) })

        let results = await mover.move(findings, helper: helper)

        let outcomes = Dictionary(uniqueKeysWithValues: results.map { ($0.item.path, $0.outcome) })
        #expect(outcomes == [
            unchanged: .moved, changed: .skipped(.changed), linked: .skipped(.symbolicLink), ownerOpen: .skipped(.inUse),
            // Only the helper's list of open files, which sees every process, names it.
            rootOpen: .skipped(.inUse), "/Library": .skipped(.protected), spotify: .moved, report: .skipped(.protected),
        ])
        #expect(exists(fixture.path("Users/me/.Trash/unchanged.bin")))
        #expect(exists(fixture.path("Users/me/.Trash/com.spotify.client/data.bin")), "another user's cache goes to the owner's Trash")
        #expect(exists(precious))
        #expect(trash.moved.isEmpty, "every item of a finding that needs administrator rights goes through the helper")
        // A move while the app runs as root is refused before any step, as `move` checks first; no test runs as root.
    }

    @Test func progressHearsOfEachItemInOrder() async throws {
        let first = try fixture.file("home/a.bin")
        let second = try fixture.file("home/b.bin")
        let heard = HeardResults()

        let results = await mover().move([try await finding(second), try await finding(first)]) { heard.results.append($0) }

        #expect(await heard.results == results)
        #expect(results.map(\.item.path) == [first, second])
    }
}

@MainActor
private final class HeardResults {
    var results: [MoveResult] = []
}
