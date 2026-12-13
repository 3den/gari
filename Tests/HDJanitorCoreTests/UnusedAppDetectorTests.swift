import Foundation
import Testing
@testable import HDJanitorCore

struct UnusedAppDetectorTests {
    let fixture: Fixture

    init() throws {
        fixture = try Fixture(in: Fixture.buildFolder)
    }

    private let dataFolders = ["Library/Application Support", "Library/Preferences", "Library/Caches", "Library/Logs"]

    private func detector(dataFolders: [String]? = nil,
                          appLastUsed: @escaping @Sendable (URL) -> Date? = { _ in .distantPast }) -> UnusedAppDetector {
        UnusedAppDetector(dataFolders: dataFolders ?? self.dataFolders, launchFolders: ["Library/LaunchAgents"],
                          appLastUsed: appLastUsed, spotlightIDs: { [] })
    }

    private func scan(_ options: ScanOptions = .fixture(.quick), detectors: [any Detector]? = nil) async throws -> ScanResult {
        try await fixture.scanner(detectors ?? [detector()]).run(options)
    }

    /// An app with an identity and something to weigh. The test dates it.
    @discardableResult
    private func app(_ relative: String = "Apps/Old.app", id: String = "com.example.Old") throws -> String {
        try fixture.app(relative, id: id)
        try fixture.file(relative + "/Contents/MacOS/old", bytes: 40_000)
        return fixture.path(relative)
    }

    private func relative(_ finding: Finding) -> [String] {
        finding.items.map { String($0.path.dropFirst(fixture.root.count + 1)) }
    }

    @Test(arguments: [(300, true), (10, false), (nil, false)] as [(Int?, Bool)])
    func appIsReportedBySpotlightLastUsedDate(lastUsedDaysAgo: Int?, reported: Bool) async throws {
        try fixture.file("Apps/Old.app/Contents/MacOS/old", bytes: 40_000)
        fixture.age("Apps", days: 300)
        let lastUsed = lastUsedDaysAgo.map { Date.now.addingTimeInterval(-Double($0) * 86400) }

        let result = try await scan(.fixture(.quick), detectors: [detector(appLastUsed: { _ in lastUsed })])

        #expect(result.paths(under: fixture.root) == (reported ? ["Apps/Old.app"] : []))
        if reported {
            let finding = try #require(result.findings.first)
            #expect(finding.category == .unusedApp)
            #expect(finding.risk == .caution)
            #expect(finding.lastUsed == lastUsed)
        }
    }

    @Test func appInsideASubfolderOfApplicationsIsFoundInEveryScope() async throws {
        try fixture.file("Apps/Suite/Tool.app/Contents/MacOS/tool", bytes: 40_000)
        fixture.age("Apps", days: 300)
        let lastUsed = Date.now.addingTimeInterval(-300 * 86400)

        for scope in [ScanScope.quick, .home, .folders([fixture.url("Apps/Suite")])] {
            let result = try await scan(.fixture(scope), detectors: [detector(appLastUsed: { _ in lastUsed })])

            #expect(result.paths(under: fixture.root) == ["Apps/Suite/Tool.app"], "scope \(scope)")
        }
    }

    @Test func recentlyInstalledAppIsLeftAlone() async throws {
        try fixture.file("Apps/New.app/Contents/MacOS/new", bytes: 40_000)
        let lastUsed = Date.now.addingTimeInterval(-300 * 86400)

        let result = try await scan(.fixture(.quick), detectors: [detector(appLastUsed: { _ in lastUsed })])

        #expect(result.findings.isEmpty)
    }

    @Test func appThatUpdatedItselfIsLeftAlone() async throws {
        try fixture.file("Apps/Old.app/Contents/MacOS/old", bytes: 40_000)
        fixture.age("Apps", days: 300)
        // The update changes what is inside, not the bundle folder's own date.
        try fixture.file("Apps/Old.app/Contents/Info.plist")

        let result = try await scan(.fixture(.quick), detectors: [detector(appLastUsed: { _ in .distantPast })])

        #expect(result.findings.isEmpty)
    }

    @Test func spotlightHasNoDateForAnItemItHasNotIndexed() throws {
        try fixture.folder("Some.app")

        #expect(spotlightLastUsed(fixture.url("Some.app")) == nil)
    }

    @Test func applicationsSubfolderWhoseEntriesCannotBeReadIsNoted() async throws {
        try fixture.file("Apps/Suite/Tool.app/Contents/MacOS/tool")
        fixture.age("Apps", days: 300)
        chmod(fixture.path("Apps/Suite"), 0o444)

        let result = try await scan(.fixture(.quick), detectors: [detector(appLastUsed: { _ in .distantPast })])

        #expect(result.findings.isEmpty)
        #expect(result.notes.isEmpty == false)
    }

    @Test func onlyAppsAreReportedInsideAnApplicationsFolder() async throws {
        try fixture.file("Apps/Suite/lib/Engine.framework/engine", bytes: 40_000)
        try fixture.file("Apps/Suite/readme.txt")
        try fixture.file("Apps/installer.dmg")
        try fixture.file("Apps/Old.app/Contents/MacOS/old", bytes: 40_000)
        fixture.age("Apps", days: 300)

        for scope in [ScanScope.quick, .home, .folders([fixture.url("Apps")])] {
            let result = try await scan(.fixture(scope), detectors: [detector(), UnusedItemDetector(junkFolders: [], cacheLocations: [])])

            #expect(result.paths(under: fixture.root) == ["Apps/Old.app"], "scope \(scope)")
        }
    }

    // MARK: What goes with the app

    @Test func dataOfTheAppsIDAndOfItsHelpersGoesWithIt() async throws {
        let app = try app()
        let files = try [
            "Library/Application Support/com.example.Old/data.bin", "Library/Caches/com.example.old.helper/blob.bin",
            "Library/Preferences/com.example.Old.plist",
        ].map { try fixture.file($0) }
        try fixture.file("Library/Application Support/com.example.Other/data.bin")
        try fixture.file("Library/Application Support/com.example.Older/data.bin")
        fixture.age(days: 300)

        let result = try await scan()

        let finding = try #require(result.findings.first)
        #expect(result.findings.count == 1)
        #expect(finding.id == "unused:" + app)
        #expect(finding.category == .unusedApp)
        #expect(finding.detector == "apps")
        #expect(finding.app?.path == app)
        #expect(relative(finding) == [
            "Apps/Old.app", "Library/Application Support/com.example.Old", "Library/Caches/com.example.old.helper",
            "Library/Preferences/com.example.Old.plist",
        ])
        let inApp = [app + "/Contents/Info.plist", app + "/Contents/MacOS/old"]
        #expect(finding.size == (inApp + files).map(Fixture.allocated).reduce(0, +))
        #expect(finding.reason == "Not opened in over 200 days, according to Spotlight")
        #expect(finding.needsAdmin == false)
        // The move measures each item again, and must get the same.
        var rules = WalkRules()
        rules.skip = { _, flags in ProtectedLocations.isRestricted(flags) }
        for item in finding.items {
            #expect(await measure(item.path, rules: rules)?.fingerprint == item.fingerprint)
        }
    }

    @Test func dataThatAnotherAppsLongerIDCoversGoesWithThatApp() async throws {
        let old = try app()
        let helper = try app("Apps/Helper.app", id: "com.example.Old.Helper")
        try fixture.file("Library/Caches/com.example.old.helper.agent/blob.bin")
        fixture.age(days: 300)

        let result = try await scan()

        let items = Dictionary(uniqueKeysWithValues: result.findings.map { ($0.id, relative($0)) })
        #expect(items == [
            "unused:" + old: ["Apps/Old.app"],
            "unused:" + helper: ["Apps/Helper.app", "Library/Caches/com.example.old.helper.agent"],
        ])
    }

    @Test func dataOfAnIDThatTwoAppsShareGoesWithNeither() async throws {
        try app()
        try app("Applications/Old copy.app")
        try fixture.file("Library/Preferences/com.example.Old.plist")
        fixture.age(days: 300)

        let result = try await scan()

        #expect(result.findings.map(\.items.count) == [1, 1])
    }

    @Test func dataThatWasUsedSinceOrCannotBeCheckedOrMovedStaysBehind() async throws {
        try app()
        try fixture.file("Library/Application Support/com.example.Old/data.bin")
        try fixture.file("Library/Caches/com.example.Old/closed/blob.bin")
        try fixture.file("Library/Preferences/com.example.Old.plist")
        fixture.age(days: 300)
        try fixture.file("Library/Logs/com.example.Old/today.log")
        chmod(fixture.path("Library/Caches/com.example.Old/closed"), 0)
        chmod(fixture.path("Library/Preferences"), 0o555)

        let result = try await scan()

        let finding = try #require(result.findings.first)
        #expect(relative(finding) == ["Apps/Old.app", "Library/Application Support/com.example.Old"])
        #expect(finding.reason.hasSuffix(". 3 of its data entries stay: used since, not readable in full, or an administrator's to move"))
        #expect(finding.needsAdmin == false)
        #expect(result.notes.count == 1)
    }

    @Test func dataOutsideTheScopeDoesNotJoin() async throws {
        let system = try Fixture()
        try system.file("Support/com.example.Old/data.bin")
        system.age(days: 300)
        try app()
        fixture.age(days: 300)
        let detector = detector(dataFolders: [system.path("Support")])

        #expect(try await scan(.fixture(.home), detectors: [detector]).findings.map(\.items.count) == [1])
        #expect(try await scan(.fixture(.quick), detectors: [detector]).findings.map(\.items.count) == [2])
    }

    @Test func launchItemThatNamesTheAppGoesWithIt() async throws {
        let app = try app()
        fixture.age(days: 300)
        try fixture.plist("Library/LaunchAgents/com.example.Old.agent.plist", ["ProgramArguments": ["/usr/bin/open", app]])
        try fixture.plist("Library/LaunchAgents/com.example.other.plist", ["Program": "/usr/bin/true"])

        // The scan knows what launch items name, and would leave the app off the list as in use.
        let finding = try #require(try await scan().findings.first)

        #expect(relative(finding) == ["Apps/Old.app", "Library/LaunchAgents/com.example.Old.agent.plist"])
    }

    @Test(arguments: [true, false])
    func launchItemThatStaysKeepsTheAppOffTheList(programIsGone: Bool) async throws {
        let app = try app()
        fixture.age(days: 300)
        // One whose program is gone is a leftover. One the owner cannot move, like those root owns, stays too.
        try fixture.plist("Library/LaunchAgents/com.example.Old.agent.plist",
                          ["Program": app + (programIsGone ? "/Contents/MacOS/gone" : "/Contents/MacOS/old")])
        if !programIsGone { chmod(fixture.path("Library/LaunchAgents"), 0o555) }

        #expect(try await scan().findings.isEmpty)
    }

    @Test func whatGoesWithAnAppIsListedNowhereElse() async throws {
        try app()
        try fixture.file("system/com.example.Old/data.bin")
        try fixture.file("caches/com.example.Old/blob.bin")
        fixture.age(days: 300)
        try fixture.file("work/copy.bin")
        var options = ScanOptions.fixture(.home)
        options.duplicateMinimum = 1
        let caches = [CacheLocation("caches", "Application cache", eachEntry: true)]
        let detectors: [any Detector] = [
            CacheDetector(locations: caches), UnusedItemDetector(junkFolders: [], cacheLocations: caches),
            detector(dataFolders: ["system", "caches"]), DuplicateDetector(),
        ]

        let result = try await scan(options, detectors: detectors)

        #expect(result.findings.map(\.category) == [.unusedApp])
        #expect(result.findings.map(relative) == [["Apps/Old.app", "caches/com.example.Old", "system/com.example.Old"]])
    }
}
