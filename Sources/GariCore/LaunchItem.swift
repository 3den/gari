import Foundation

/// A launch agent or daemon, read as data. It is inspected only: never started, unloaded, or changed.
struct LaunchItem {
    var path: String
    let label: String
    let associatedIDs: [String]
    /// The program first, then its arguments.
    var arguments: [String]

    init(path: String, plist: [String: Any]) {
        self.path = path
        let name = split(path).name
        let label = plist["Label"] as? String ?? ""
        self.label = label.isEmpty ? String(name.dropLast(".plist".count)) : label
        let ids = plist["AssociatedBundleIdentifiers"]
        self.associatedIDs = ids as? [String] ?? (ids as? String).map { [$0] } ?? []
        let arguments = plist["ProgramArguments"] as? [String] ?? []
        // `Program` names the file that runs. The first argument is then only the name it runs under.
        self.arguments = (plist["Program"] as? String).map { [$0] + arguments } ?? arguments
    }

    /// The launch items in the folders. One that cannot be read is noted through `rules`.
    static func all(in folders: [String], rules: WalkRules) -> [LaunchItem] {
        var items: [LaunchItem] = []
        for folder in folders {
            rules.entries(of: folder) { entry in
                let name = String(cString: entry.name)
                guard entry.kind == .file, !entry.isPlaceholder, name.lowercased().hasSuffix(".plist") else { return }
                let path = folder + "/" + name
                if let plist = readPropertyList(path, limit: 1 << 20, helper: rules.helper) {
                    items.append(LaunchItem(path: path, plist: plist))
                } else {
                    rules.note(path, "Could not inspect the launch item")
                }
            }
        }
        return items
    }

    /// The absolute paths the item names as its program or an argument, each also with its links resolved, as
    /// `normalized` gives them.
    var namedPaths: Set<String> {
        Set(arguments.filter { $0.hasPrefix("/") }.flatMap { argument in
            let path = URL(filePath: argument).standardized.path(percentEncoded: false)
            return [normalized(path), normalized(realPath(path))]
        })
    }

    /// True when the item names the location, or something inside it. Such an item keeps the location in use.
    func names(_ location: String) -> Bool {
        namedPaths.contains { isInside($0, normalized(location)) }
    }

    /// The program's path, when nothing is there any more.
    var missingProgram: String? {
        guard let program = arguments.first, program.hasPrefix("/") else { return nil }
        // A program on a disk that is not connected is not gone.
        func isOnAnotherDisk(_ path: String) -> Bool { isInside(path.lowercased(), "/volumes") }
        let path = URL(filePath: program).standardized.path(percentEncoded: false)
        var info = stat()
        guard !isOnAnotherDisk(path), stat(path, &info) != 0, errno == ENOENT || errno == ENOTDIR else { return nil }
        // The nearest thing that is there can be a link that leads to such a disk.
        var existing = path
        while existing != "/", lstat(existing, &info) != 0 { existing = split(existing).parent }
        if info.st_mode & S_IFMT == S_IFLNK,
           let target = try? FileManager.default.destinationOfSymbolicLink(atPath: existing), isOnAnotherDisk(target) { return nil }
        return path
    }

    /// The first path the item names that lies in a temporary, cache, or Downloads folder.
    func watchedPath(home: String) -> String? {
        let temporary = ["/tmp", "/private/tmp", "/var/tmp", "/private/var/tmp", "/var/folders", "/private/var/folders"]
        let watched = (temporary + ["/Library/Caches", home + "/Library/Caches", home + "/.cache", home + "/Downloads"])
            .map { $0.lowercased() }
        return arguments.lazy.filter { $0.hasPrefix("/") }
            .map { URL(filePath: $0).standardized.path(percentEncoded: false) }
            .first { path in watched.contains { isInside(path.lowercased(), $0) } }
    }

    /// True when the item has a shell run a download.
    var pipesDownloadIntoShell: Bool {
        guard let program = arguments.first, ["sh", "bash", "zsh", "dash", "ksh"].contains(split("/" + program).name),
              // The option may be joined with others, as in `-lc`.
              let option = arguments.firstIndex(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("c") })
        else { return false }
        let command = arguments[(option + 1)...].joined(separator: " ")
        return command.contains(#/\b(?:curl|wget)\b/#) && command.contains(#/\|\s*(?:/bin/)?(?:ba|z)?sh\b/#)
    }

    /// The reason identifies the indicator. The separate search line gives the program, never its arguments.
    func searchDetails(home: String, device: Int32) -> String {
        let (folder, name) = split(path)
        let kind = split(folder).name == "LaunchDaemons" ? "launch daemon" : "launch agent"
        let program = arguments.first ?? ""
        let shown = program.hasPrefix("/") ? displayPath(URL(filePath: program), home: URL(filePath: home)) : program
        var parts = ["\(label) \(kind)", "program \(shown)"]
        let ids = associatedIDs.isEmpty ? [LeftoverDetector.bundleID(of: name)].compactMap { $0 } : associatedIDs
        if !ids.isEmpty { parts.append((ids.count == 1 ? "ID " : "IDs ") + ids.joined(separator: ", ")) }
        parts.append(codeSigner(of: program, device: device).description)
        return sanitized(parts.joined(separator: ", "))
    }

    /// Why the item may be malware. Only the path that triggered the indicator is included here.
    func indicator(home: String) -> String? {
        var hints: [String] = []
        if let path = watchedPath(home: home) {
            hints.append("uses a temporary, cache, or Downloads path, " + displayPath(URL(filePath: path), home: URL(filePath: home)))
        }
        if pipesDownloadIntoShell { hints.append("downloads content and pipes it into a shell") }
        return hints.isEmpty ? nil : "Possible indicator: this launch item " + hints.joined(separator: ", and ")
    }
}

/// True when the item lies directly in a launch-item folder.
public func isLaunchItem(_ url: URL, home: URL = .homeDirectory) -> Bool {
    launchItemFolders.resolved(home: realPath(home.path(percentEncoded: false)))
        .contains(split(url.path(percentEncoded: false)).parent)
}

extension LaunchItem {
    /// No known app, including apps identified by Spotlight, matches any of the associated IDs or their vendors.
    func isOrphan(among installed: Set<String>) -> Bool {
        guard !installed.isEmpty, !associatedIDs.isEmpty else { return false }
        return associatedIDs.allSatisfy { id in
            let key = id.lowercased()
            guard LeftoverDetector.bundleID(of: key) == key, !key.hasPrefix("com.apple."), !key.contains(".com.apple.") else { return false }
            let vendor = key.split(separator: ".")[1]
            return !installed.contains { $0.contains(vendor) }
        }
    }
}
