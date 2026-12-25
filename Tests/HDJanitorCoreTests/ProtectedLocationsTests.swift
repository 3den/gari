import Darwin
import Testing
@testable import HDJanitorCore

struct ProtectedLocationsTests {
    let protected = ProtectedLocations.standard(home: "/Users/me")

    @Test(arguments: [
        "/System", "/System/Volumes/Data/Users/me", "/usr/bin", "/usr/lib/dyld", "/bin", "/sbin", "/dev",
        "/Volumes", "/Volumes/Backup/x", "/private/var/db/receipts", "/private/var/vm", "/.vol",
        "/Users/other", "/Users/other/Public",
    ])
    func protectedLocationIsNeverEntered(path: String) {
        #expect(protected.covers(path))
    }

    @Test(arguments: [
        "/", "/usr", "/usr/local", "/usr/local/bin/tool", "/Users", "/Users/me", "/Users/me/Code", "/Users/Shared/x",
        "/Library/Caches", "/private/var/log", "/opt/homebrew",
    ])
    func otherLocationIsEntered(path: String) {
        #expect(protected.covers(path) == false)
    }

    @Test func restrictedFlagStopsTheScanExceptAtUsr() {
        let restricted = UInt32(SF_RESTRICTED)

        #expect(protected.isNeverEntered("/Library/Apple", flags: restricted))
        #expect(protected.isNeverEntered("/Library/Apple", flags: 0) == false)
        #expect(protected.isNeverEntered("/usr", flags: restricted) == false, "the scan passes through /usr to reach /usr/local")
    }

    @Test func locationUnderSystemIntegrityProtectionIsCoveredWhateverTheTablesSay() throws {
        var info = stat()
        try #require(lstat("/bin", &info) == 0 && ProtectedLocations.isRestricted(info.st_flags))

        #expect(ProtectedLocations().covers("/bin/ls"))
    }

    @Test func homeDeeperUnderUsersIsEntered() {
        let nested = ProtectedLocations.standard(home: "/Users/students/me")

        #expect(nested.covers("/Users/students/me/Code") == false)
        #expect(nested.covers("/Users/other"))
    }

    @Test func onlyTheTopOfAnotherUsersHomeIsThatHome() {
        #expect(protected.isAnotherHome("/Users/other"))
        #expect(protected.isAnotherHome("/Users/other/Public") == false)
        #expect(protected.isAnotherHome("/Users/me") == false)
        #expect(protected.isAnotherHome("/Users/Shared") == false)
    }

    @Test(arguments: [
        "/", "/Users/me", "/Users/me/Documents", "/Users/me/Downloads", "/Applications", "/Users", "/Users/Shared",
        "/opt", "/private/var", "/Library", "/Library/Application Support", "/usr/local", "/usr/local/lib",
    ])
    func containerIsNeverReportedWhole(path: String) {
        #expect(protected.isNeverWhole(path))
    }

    @Test(arguments: ["/Users/me/Code", "/Users/me/Documents/Old", "/Library/Application Support/Vendor", "/opt/tool", "/usr/local/lib/thing"])
    func ordinaryFolderMayBeReportedWhole(path: String) {
        #expect(protected.isNeverWhole(path) == false)
    }

    @Test(arguments: [
        ("/Library/Extensions/Foo.kext", false), ("/Library/Security/SecurityAgentPlugins/Foo.bundle", false),
        ("/Library/Audio/Plug-Ins/HAL/Foo.driver", false), ("/Library/Caches/com.example", true),
        ("/Library/PrivilegedHelperTools/com.example.helper", true),
    ])
    func systemSupportFoldersAreNeverListed(path: String, listed: Bool) async throws {
        let fixture = try Fixture()

        let result = try await fixture.scanner([AdminFixedDetector(findings: [finding(path, size: 150_000_000)])]).run(ScanOptions())

        #expect(result.findings.map(\.id) == (listed ? ["stub:" + path] : []))
        for name in [
            "Extensions", "SystemExtensions", "DriverExtensions", "StagedExtensions", "StagedDriverExtensions", "KernelCollections",
            "Filesystems", "Security", "DirectoryServices", "OpenDirectory", "Keychains", "Preferences", "Frameworks", "Components",
            "Audio", "CoreMediaIO", "Printers", "Image Capture", "Input Methods", "Keyboard Layouts",
        ] {
            #expect(ProtectedLocations.isNeverListed("/Library/" + name + "/Foo"))
        }
    }
}
