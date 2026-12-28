import CryptoKit
import Darwin
import Foundation
import MachO
import Security

/// Preflight never authorizes launch. Each start takes a fresh, verified snapshot.
public enum HelperTrust: Sendable, Equatable {
    case ready
    case unavailable(String)

    private static let identifier = "work.cleah.Gari.helper"
    static let installedPath = "/Library/PrivilegedHelperTools/" + identifier
    static let refusal = HelperTrust.unavailable("Gari couldn’t verify the app, its helper or the temporary folder. You can still use standard mode.")

    enum Build {
        case local(digest: String)
        case release(digest: String, team: String, arm64: String, x86_64: String)
    }

    struct Snapshot: Sendable {
        let bytes: Data
        let digest: String
    }

    struct Node {
        var uid: uid_t
        var mode: mode_t
        var hasACL, safeMount: Bool

        var protected: Bool { uid == 0 && mode & 0o022 == 0 && !hasACL && safeMount }
    }

    struct Slice {
        let identifier: String
        let team: String?
        let hardened: Bool
        let hash: String
    }

    @concurrent public static func check() async -> HelperTrust {
        snapshot() == nil ? refusal : .ready
    }

    static func snapshot() -> Snapshot? {
        guard let file = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "GariHelper"),
              let build = runningBuild() else { return nil }
        return evaluate(file: file, build: build, node: inspect) { arch in
            signedSlice(file, arch: arch, release: arch != nil)
        }
    }

    static func evaluate(file: URL, build: Build?, node: (String) throws -> Node?, slice: (String?) -> Slice?) -> Snapshot? {
        guard let build else { return nil }
        // Every ancestor is protected before checking the next. Only root can create the private staging directory.
        for path in ["/", "/private", "/private/var", "/private/var/db"] {
            guard let folder = try? node(path), folder.protected, folder.mode & S_IFMT == S_IFDIR else { return nil }
        }
        guard let bytes = readFile(file.path(percentEncoded: false), { fd, info -> Data? in
            guard info.st_nlink == 1, (1...32 * 1024 * 1024).contains(info.st_size) else { return nil }
            var data = Data(count: Int(info.st_size))
            guard data.withUnsafeMutableBytes({ read(fd, at: 0, into: $0) }) == Int(info.st_size) else { return nil }
            return data
        }) else { return nil }
        let digest = hex(SHA256.hash(data: bytes))
        switch build {
        case .local(let expected):
            guard digest == expected, let code = slice(nil), code.identifier == identifier,
                  code.team == nil, code.hardened else { return nil }
        case .release(let expected, let team, let arm64, let x86_64):
            guard digest == expected else { return nil }
            for (name, hash) in [("arm64", arm64), ("x86_64", x86_64)] {
                guard let code = slice(name), code.identifier == identifier, code.team == team,
                      code.hardened, code.hash == hash else { return nil }
            }
        }
        return Snapshot(bytes: bytes, digest: digest)
    }

    private static func inspect(_ path: String) throws -> Node? {
        var info = stat()
        guard fstatat(AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0 else {
            if errno == ENOENT { return nil }
            throw POSIXError(.EACCES)
        }
        var volume = statfs()
        guard statfs(path, &volume) == 0 else { throw POSIXError(.EIO) }
        let mount = withUnsafeBytes(of: volume.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let safeMount = (mount == "/" || mount == "/System/Volumes/Data") &&
            volume.f_flags & UInt32(MNT_LOCAL | MNT_IGNORE_OWNERSHIP | MNT_NOEXEC) == UInt32(MNT_LOCAL)
        // Darwin reports ENOENT when there is no extended ACL. Refuse any other uncertainty.
        let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED)
        guard acl != nil || errno == ENOENT else { throw POSIXError(.EACCES) }
        if let acl { acl_free(UnsafeMutableRawPointer(acl)) }
        return Node(uid: info.st_uid, mode: info.st_mode, hasACL: acl != nil, safeMount: safeMount)
    }

    private static func requirement(_ id: String, release: Bool) -> SecRequirement? {
        var rule = "identifier \"\(id)\""
        if release {
            rule += " and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            rule += " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        }
        var result: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &result) == errSecSuccess else { return nil }
        return result
    }

    private static func verifiedInfo(_ code: SecStaticCode, _ rule: SecRequirement, release: Bool) -> [String: Any]? {
        let flags: SecCSFlags = [.noNetworkAccess, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)]
        var info: CFDictionary?
        guard SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let fields = info as? [String: Any], let raw = fields[kSecCodeInfoFlags as String] as? UInt32 else { return nil }
        let signature = SecCodeSignatureFlags(rawValue: raw)
        guard signature.contains(.runtime), signature.contains(.adhoc) != release else { return nil }
        return fields
    }

    private static func runningBuild() -> Build? {
        // Read the main executable's mapped, signed section. Even a newly re-signed bundle cannot replace this pin.
        var size: UInt = 0
        guard let section = getsectiondata(#dsohandle.assumingMemoryBound(to: mach_header_64.self),
                                           "__TEXT", "__gari_helper", &size), size == 70 || size == 72 else { return nil }
        let binding = String(decoding: UnsafeBufferPointer(start: section, count: Int(size)), as: UTF8.self)
        let release = binding.hasPrefix("release:")
        guard release || binding.hasPrefix("local:") else { return nil }
        let digest = String(binding.suffix(64))
        var running: SecCode?
        var code: SecStaticCode?
        guard let rule = requirement("work.cleah.Gari", release: release),
              SecCodeCopySelf([], &running) == errSecSuccess, let running,
              SecCodeCheckValidity(running, [.noNetworkAccess], rule) == errSecSuccess,
              SecCodeCopyStaticCode(running, [], &code) == errSecSuccess, let code,
              let fields = verifiedInfo(code, rule, release: release) else { return nil }
        if !release { return .local(digest: digest) }
        guard let team = fields[kSecCodeInfoTeamIdentifier as String] as? String,
              let plist = fields[kSecCodeInfoPList as String] as? [String: Any],
              let arm = plist["GariHelperArm64"] as? String, let intel = plist["GariHelperX86_64"] as? String else { return nil }
        return .release(digest: digest, team: team, arm64: arm, x86_64: intel)
    }

    private static func signedSlice(_ file: URL, arch: String?, release: Bool) -> Slice? {
        var code: SecStaticCode?
        let attributes = arch.map { [kSecCodeAttributeArchitecture as String: $0] } ?? [:]
        guard let rule = requirement(identifier, release: release),
              SecStaticCodeCreateWithPathAndAttributes(file as CFURL, [], attributes as CFDictionary, &code) == errSecSuccess,
              let code, let fields = verifiedInfo(code, rule, release: release),
              let id = fields[kSecCodeInfoIdentifier as String] as? String,
              let hash = fields[kSecCodeInfoUnique as String] as? Data else { return nil }
        return Slice(identifier: id, team: fields[kSecCodeInfoTeamIdentifier as String] as? String, hardened: true, hash: hex(hash))
    }
}

private func hex(_ bytes: some Sequence<UInt8>) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}
