import Foundation
import Testing
@testable import HDJanitorCore

struct LeftoverDetectorTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture()
        try fixture.app("Apps/Installed.app", id: "com.example.Installed")
    }

    private let dataFolders = ["Library/Application Support", "Library/Saved Application State", "Library/Preferences",
                               "Library/HTTPStorages", "Library/Caches"]

    private func detector(dataFolders: [String]? = nil, launchFolders: [String] = ["Library/LaunchAgents"],
                          spotlight: Set<String> = []) -> LeftoverDetector {
        LeftoverDetector(dataFolders: dataFolders ?? self.dataFolders, launchFolders: launchFolders, spotlightIDs: { spotlight })
    }

    private func scan(_ detector: LeftoverDetector? = nil, scope: ScanScope = .quick) async throws -> ScanResult {
        try await fixture.scanner([detector ?? self.detector()]).run(.fixture(scope))
    }

    /// Writes a file and dates it before the cutoff.
    @discardableResult
    private func oldFile(_ relative: String) throws -> String {
        let path = try fixture.file(relative)
        fixture.age("Library", days: 300)
        return path
    }

    @Test(arguments: [
        ("com.example.Gone", "com.example.Gone"),
        ("com.example.Gone.plist", "com.example.Gone"),
        ("com.example.Gone.savedState", "com.example.Gone"),
        ("com.example.Gone.binarycookies", "com.example.Gone"),
        ("group.com.example.Gone.plist", "com.example.Gone"),
        ("systemgroup.com.apple.thing", "com.apple.thing"),
        ("EQHXZ8M8AV.group.com.example.Gone", "com.example.Gone"), ("243LU875E5.groups.com.apple.podcasts", "groups.com.apple.podcasts"),
        ("com.example.gone_2.helper-tool", "com.example.gone_2.helper-tool"),
        ("zoom.us", nil), ("Logitech.localized", nil), ("default.store", nil), ("default.store-wal", nil), ("Adobe", nil),
        ("1com.example.gone", nil), ("com..gone", nil), ("com.example.gone app", nil), ("", nil),
    ] as [(String, String?)])
    func bundleIDIsReadFromANameOfThreePartsOrMore(name: String, id: String?) {
        #expect(LeftoverDetector.bundleID(of: name) == id)
    }

    @Test func oneFindingPerBundleIDCollectsEveryLocation() async throws {
        let files = try [
            "Library/Application Support/com.example.Gone/data.bin", "Library/Caches/com.example.gone/data.bin",
            "Library/Preferences/com.example.Gone.plist", "Library/HTTPStorages/com.example.Gone.binarycookies",
            "Library/Saved Application State/com.example.Gone.savedState/window.data",
        ].map(oldFile)

        let result = try await scan()

        let finding = try #require(result.findings.first)
        #expect(result.findings.count == 1)
        #expect(finding.id == "leftover:com.example.gone")
        #expect(finding.category == .leftover)
        #expect(finding.risk == .review)
        #expect(finding.detector == "leftovers")
        #expect(finding.size == files.map(Fixture.allocated).reduce(0, +))
        #expect(finding.items.map { String($0.path.dropFirst(fixture.root.count + 1)) } == [
            "Library/Application Support/com.example.Gone", "Library/Caches/com.example.gone",
            "Library/HTTPStorages/com.example.Gone.binarycookies", "Library/Preferences/com.example.Gone.plist",
            "Library/Saved Application State/com.example.Gone.savedState",
        ])
        #expect(finding.needsAdmin == false)
        let lastUsed = try #require(finding.lastUsed)
        #expect(abs(lastUsed.timeIntervalSinceNow + 300 * 86400) < 3600)
        let item = try #require(finding.items.first)
        #expect(await measure(item.path, rules: WalkRules())?.fingerprint == item.fingerprint)
    }

    @Test(arguments: ["com.example.Installed", "com.example.installed", "com.example.Installed.helper", "com.apple.Thing", "group.com.apple.mail",
                      "EQHXZ8M8AV.group.com.example.Installed", "243LU875E5.groups.com.apple.podcasts"])
    func dataOfInstalledAndSystemSoftwareIsNotALeftover(name: String) async throws {
        try oldFile("Library/Application Support/\(name)/data.bin")

        #expect(try await scan().findings.isEmpty)
    }

    @Test func anIDThatOnlyStartsWithTheSameLettersIsALeftover() async throws {
        try oldFile("Library/Application Support/com.example.Installed2/data.bin")

        #expect(try await scan().findings.map(\.id) == ["leftover:com.example.installed2"])
    }

    @Test func appInAFolderInsideApplicationsIsInstalled() async throws {
        try fixture.app("Apps/Vendor/Nested.app", id: "com.example.Nested")
        try fixture.app("Applications/Own.app", id: "com.example.Own")
        try oldFile("Library/Application Support/com.example.Nested/data.bin")
        try oldFile("Library/Application Support/com.example.Own/data.bin")

        #expect(try await scan().findings.isEmpty)
    }

    @Test func appThatOnlySpotlightKnowsIsInstalled() async throws {
        try oldFile("Library/Application Support/com.example.Elsewhere/data.bin")

        #expect(try await scan(detector(spotlight: ["com.example.elsewhere"])).findings.isEmpty)
        #expect(try await scan().findings.count == 1, "without Spotlight, the folders alone decide")
    }

    @Test func nothingIsALeftoverWhenNoAppCanBeIdentified() async throws {
        try FileManager.default.removeItem(atPath: fixture.path("Apps"))
        try oldFile("Library/Application Support/com.example.Gone/data.bin")

        #expect(try await scan().findings.isEmpty)
    }

    @Test func appWithoutAReadableIdentityIsNoted() async throws {
        try fixture.file("Apps/Broken.app/Contents/Info.plist")

        let result = try await scan()

        #expect(result.notes.map { $0.location.path(percentEncoded: false) } == [fixture.path("Apps/Broken.app/Contents/Info.plist")])
    }

    @Test func oneLocationInUseKeepsTheWholeID() async throws {
        try oldFile("Library/Application Support/com.example.Gone/data.bin")
        try fixture.file("Library/Caches/com.example.Gone/fresh.bin")

        #expect(try await scan().findings.isEmpty)
    }

    @Test func oneLocationThatCannotBeReadKeepsTheWholeID() async throws {
        try oldFile("Library/Application Support/com.example.Gone/data.bin")
        try oldFile("Library/Caches/com.example.Gone/closed/data.bin")
        chmod(fixture.path("Library/Caches/com.example.Gone/closed"), 0)

        let result = try await scan()

        #expect(result.findings.isEmpty)
        #expect(result.notes.count == 1)
    }

    @Test func itemOutsideTheHomeFolderIsCautionAndMayNeedAnAdministrator() async throws {
        let system = try Fixture()
        try system.file("Preferences/com.example.Gone.plist")
        system.age(days: 300)
        chmod(system.path("Preferences"), 0o555)

        let result = try await scan(detector(dataFolders: [system.path("Preferences")]))

        #expect(result.findings.map(\.risk) == [.caution])
        #expect(result.findings.map(\.needsAdmin) == [true])
    }

    @Test func onlyLocationsInsideTheScopeAreRead() async throws {
        try oldFile("Library/Caches/com.example.Gone/data.bin")
        try oldFile("Library/Application Support/com.example.Gone/data.bin")

        let result = try await scan(scope: .folders([fixture.url("Library/Caches")]))

        #expect(result.findings.flatMap(\.items).map(\.path) == [fixture.path("Library/Caches/com.example.Gone")])
    }

    @Test func locationBehindALinkIsNotScanned() async throws {
        let elsewhere = try Fixture()
        try elsewhere.file("com.example.Gone/data.bin")
        elsewhere.age(days: 300)
        try fixture.folder("Library")
        try FileManager.default.createSymbolicLink(atPath: fixture.path("Library/Caches"), withDestinationPath: elsewhere.root)

        #expect(try await scan().findings.isEmpty)
    }

    @Test func linkedFileOfAnIDInUseStillCountsForOtherFindings() async throws {
        let file = try fixture.file("Library/Caches/com.example.Gone/fresh.bin")
        try fixture.folder("Library/Caches/other")
        try FileManager.default.linkItem(atPath: file, toPath: fixture.path("Library/Caches/other/fresh.bin"))

        let result = try await fixture.scanner([detector(), CacheDetector(locations: [CacheLocation("Library/Caches/other", "Cache")])])
            .run(.fixture(.quick))

        #expect(result.findings.map(\.size) == [Fixture.allocated(file)])
    }

    // MARK: Launch items

    @Test func launchItemWhoseProgramIsGoneIsALeftoverWhateverItsAge() async throws {
        try fixture.plist("Library/LaunchAgents/com.example.agent.plist", ["ProgramArguments": ["/nonexistent-hdjanitor/tool", "--secret"]])

        let finding = try #require(try await scan().findings.first)

        #expect(finding.id == "leftover:com.example.agent")
        #expect(finding.items.map(\.path) == [fixture.path("Library/LaunchAgents/com.example.agent.plist")])
        #expect(finding.related.map { $0.path(percentEncoded: false) } == ["/nonexistent-hdjanitor/tool"])
        #expect(finding.reason == "Launch item whose program is gone: /nonexistent-hdjanitor/tool")
    }

    @Test func launchItemJoinsTheDataOfItsID() async throws {
        try oldFile("Library/Application Support/com.example.Gone/data.bin")
        try fixture.plist("Library/LaunchAgents/com.example.Gone.plist", ["Program": "/nonexistent-hdjanitor/tool"])

        let result = try await scan()

        #expect(result.findings.count == 1)
        #expect(result.findings.first?.items.count == 2)
    }

    @Test func launchItemThatNamesTheDataGoesWithIt() async throws {
        let fixture = try Fixture(in: Fixture.buildFolder)
        try fixture.app("Apps/Installed.app", id: "com.example.Installed")
        let tool = try fixture.file("Library/Application Support/com.example.Gone/bin/tool")
        fixture.age("Library", days: 300)
        try fixture.plist("Library/LaunchAgents/com.example.Gone.agent.plist", ["Program": tool])
        try fixture.plist("Library/LaunchAgents/com.example.other.plist", ["Program": "/usr/bin/true"])

        // The scan knows what launch items name, and would leave the data off the list as in use.
        let finding = try #require(try await fixture.scanner([detector()]).run(.fixture(.quick)).findings.first)

        #expect(finding.items.map { String($0.path.dropFirst(fixture.root.count + 1)) } == [
            "Library/Application Support/com.example.Gone", "Library/LaunchAgents/com.example.Gone.agent.plist",
        ])
        #expect(finding.reason.hasSuffix(". A launch item that names it goes with it"))
    }

    @Test func dataOfNoSizeIsNotALeftover() async throws {
        try fixture.folder("Library/Application Support/com.example.Gone")
        fixture.age("Library", days: 300)

        #expect(try await scan().findings.isEmpty)
    }

    @Test func launchItemThatMayBeMalwareIsNotALeftover() async throws {
        try fixture.plist("Library/LaunchAgents/com.example.agent.plist", ["Program": "/tmp/nonexistent-hdjanitor"])

        #expect(try await scan().findings.isEmpty)
    }

    @Test func launchItemThatCannotBeReadIsNoted() async throws {
        try fixture.file("Library/LaunchAgents/com.example.broken.plist")

        let result = try await scan()

        #expect(result.findings.isEmpty)
        #expect(result.notes.count == 1)
    }
}

extension LeftoverDetectorTests {
    private func orphanFixture() throws -> Fixture {
        let tree = try Fixture(in: Fixture.buildFolder)
        try tree.app("Apps/Editor.app", id: "com.acme.editor")
        return tree
    }

    @Test(arguments: ["org.nixos.nix-daemon", "sh.brew.ollama", "com.example.gone.agent"])
    func launchItemWithoutAssociatedIDsIsNotAnOrphan(name: String) async throws {
        let tree = try orphanFixture()
        let program = try tree.file("bin/tool")
        try tree.plist("Library/LaunchAgents/\(name).plist", ["Program": program, "Label": name])
        let control = try tree.plist("Library/LaunchAgents/control.plist", [
            "Program": program, "AssociatedBundleIdentifiers": "com.example.gone",
        ])

        let result = try await tree.scanner([detector()]).run(.fixture(.quick))
        #expect(result.findings.flatMap(\.items).map(\.path) == [control])
    }

    @Test(arguments: [
        (["us.zoom.xos"], "us.zoom.xos", false),
        (["com.google.GoogleUpdater"], "com.google.Chrome", false),
        (["com.microsoft.EdgeUpdater"], "com.microsoft.VSCode", false),
        (["com.dropbox.DropboxUpdater"], "com.getdropbox.dropbox", false),
        (["com.example.tool"], "com.example.tool", true),
        (["com.apple.example"], "com.acme.editor", false),
        (["com.example.gone", "org.other.tool"], "org.other.tool", false),
    ])
    func launchItemOfAnInstalledAppOrVendorIsNotAnOrphan(ids: [String], installed: String, spotlight: Bool) async throws {
        let tree = try orphanFixture()
        try tree.app(spotlight ? "Tools/Tool.app" : "Apps/Tool.app", id: installed)
        let program = try tree.file("Library/Application Support/GoogleUpdater.app/Contents/MacOS/tool")
        try tree.plist("Library/LaunchAgents/test.plist", ["Program": program, "AssociatedBundleIdentifiers": ids])
        let control = try tree.plist("Library/LaunchAgents/control.plist", [
            "Program": program, "AssociatedBundleIdentifiers": ["com.absent.editor"],
        ])

        let scanner = tree.scanner([detector(spotlight: spotlight ? [installed] : [])])
        #expect(try await scanner.run(.fixture(.quick)).findings.flatMap(\.items).map(\.path) == [control])
    }

    @Test(arguments: [
        ("com.microsoft.EdgeUpdater", "stopped", true),
        ("com.example.gone", "stopped", false),
        ("com.example.gone", "running", false),
        ("com.example.gone", "no snapshot", false),
        ("com.example.gone", "missing", false),
    ])
    func stoppedOrphanIsACautionLeftover(id: String, state: String, admin: Bool) async throws {
        let tree = try orphanFixture()
        let folder = admin ? "Library/LaunchDaemons" : "Library/LaunchAgents"
        let program = state == "missing" ? tree.path("missing") : try tree.file("program")
        let path = try tree.plist("\(folder)/\(id).wake.plist", ["AssociatedBundleIdentifiers": id, "Program": program])
        if admin { chmod(tree.path(folder), 0o555) }
        let scanner = DiskScanner(detectors: [detector(launchFolders: [folder])], home: tree.url(""), applications: tree.url("Apps"),
                                  openFiles: { state == "no snapshot" ? nil : OpenFiles(paths: state == "running" ? [program] : []) })
        let result = try await scanner.run(.fixture(.quick))
        if state == "running" || state == "no snapshot" {
            #expect(result.findings.isEmpty)
            return
        }
        let finding = try #require(result.findings.first)
        #expect(result.findings.count == 1)
        #expect(finding.items.map(\.path) == [path])
        #expect(finding.category == .leftover)
        if state == "missing" {
            #expect(finding.reason == "Launch item whose program is gone: ~/missing")
            return
        }
        #expect(finding.needsAdmin == admin)
        #expect(finding.risk == .caution)
        #expect(finding.reason == "No installed app has the ID \(id), the only sign this job is unused")
    }

    @Test func orphanWithMultipleIDsLeavesDataAndProgramInPlace() async throws {
        let tree = try orphanFixture()
        let ids = ["com.example.gone", "org.other.tool"]
        for id in ids { try tree.file("Library/Application Support/\(id)/data") }
        let program = try tree.file("usr/local/libexec/shared-helper")
        chmod(program, 0o755)
        tree.age(days: 300)
        let path = try tree.plist("Library/LaunchAgents/com.example.shared.plist", [
            "AssociatedBundleIdentifiers": ids, "Program": program,
        ])
        var detector = detector()
        detector.libexec = tree.path("usr/local/libexec")
        let result = try await tree.scanner([detector]).run(.fixture(.quick))
        #expect(result.findings.count == 1)
        let finding = try #require(result.findings.first)
        #expect(finding.items.map(\.path) == [path])
        #expect(finding.risk == .caution)
        #expect(finding.reason == "No installed app has any of the IDs com.example.gone, org.other.tool, the only sign this job is unused")
    }

    @Test(arguments: [
        ("Application Support/com.example.gone", 300, true),
        ("Application Support/com.example.gone", 10, false),
        ("PrivilegedHelperTools/com.example.gone.helper", 300, true),
    ])
    func orphanDataJoinsOnlyAfterTheUnusedPeriod(entry: String, days: Int, joins: Bool) async throws {
        let tree = try orphanFixture()
        let helper = entry.hasPrefix("PrivilegedHelperTools/")
        let data = "Library/" + entry
        try tree.file(helper ? data : data + "/file")
        let program = helper ? tree.path(data) : try tree.file("program")
        tree.age(data, days: days)
        if helper { chmod(tree.path("Library/PrivilegedHelperTools"), 0o555) }
        let job = try tree.plist("Library/LaunchAgents/com.example.gone.helper.plist", [
            "AssociatedBundleIdentifiers": "com.example.gone", "Program": program,
        ])
        let scanner = tree.scanner([detector(dataFolders: dataFolders + ["Library/PrivilegedHelperTools"])])
        let result = try await scanner.run(.fixture(.quick))
        #expect(result.findings.count == 1)
        let finding = try #require(result.findings.first)
        #expect(finding.risk == .caution)
        #expect(finding.needsAdmin == helper)
        #expect(finding.items.map(\.path).sorted() == (joins ? [job, tree.path(data)] : [job]).sorted())
    }

    @Test(arguments: [
        ("usr/local/libexec/gone-helper", 300, "unsigned", true),
        ("usr/local/libexec/gone-helper", 10, "unsigned", false),
        ("usr/local/libexec/gone-helper", 300, "Apple", false),
        ("usr/libexec/example", 300, "unsigned", false),
        ("Library/PrivilegedHelperTools/com.apple.example", 300, "system job", false),
        ("Library/Extensions/Gone.kext/Contents/MacOS/Gone", 300, "unsigned", false),
        ("usr/local/bin/gone-helper", 300, "unsigned", false),
        ("usr/local/libexec/gone-helper", 300, "no execute", false),
        ("usr/local/libexec/gone-helper", 300, "unknown", false),
    ])
    func orphanProgramJoinsOnlyWhenUnusedAndNotApples(name: String, days: Int, kind: String, joins: Bool) async throws {
        let tree = try orphanFixture()
        let program = try tree.file(name)
        if kind == "Apple" {
            try Data(contentsOf: URL(filePath: "/usr/bin/true")).write(to: tree.url(name))
        }
        chmod(program, kind == "unknown" ? 0o111 : kind == "no execute" ? 0o644 : 0o755)
        tree.age(name, days: days)
        let id = kind == "system job" ? "com.apple.example" : "com.example.gone"
        let path = try tree.plist("Library/LaunchAgents/\(id).plist", ["Program": program, "AssociatedBundleIdentifiers": [id]])
        var detector = detector()
        detector.libexec = tree.path("usr/local/libexec")
        let findings = try await tree.scanner([detector]).run(.fixture(.quick)).findings
        if kind == "system job" {
            #expect(findings.isEmpty)
        } else {
            #expect(findings.count == 1)
            #expect(findings.flatMap(\.items).map(\.path).sorted() == (joins ? [path, program] : [path]).sorted())
        }
    }
}
