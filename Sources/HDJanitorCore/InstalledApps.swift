import CoreServices
import Foundation

/// The bundle IDs, in lower case, of every app in Spotlight's index. Empty when Spotlight is unavailable.
/// It asks for the index alone, so it reads no app and enters no other disk.
public func spotlightBundleIDs() -> Set<String> {
    let query = MDQueryCreate(kCFAllocatorDefault, "kMDItemContentTypeTree == 'com.apple.application'" as CFString,
                              [kMDItemCFBundleIdentifier] as CFArray, nil)
    guard let query, MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
    let values = MDQueryCopyValuesOfAttribute(query, kMDItemCFBundleIdentifier) as? [Any] ?? []
    return Set(values.compactMap { ($0 as? String)?.lowercased() })
}

/// The bundle IDs, in lower case, of the apps in the folder and in the folders inside it, one for each app.
func bundleIDs(inAppsOf folder: String, context: ScanContext) -> [String] {
    var ids: [String] = []
    var folders: [String] = []
    context.walkRules().entries(of: folder) { entry in
        guard entry.kind == .directory, !entry.isMountPoint, !entry.isPlaceholder,
              entry.name.pointee != UInt8(ascii: ".") else { return }
        let name = String(cString: entry.name)
        guard name.lowercased().hasSuffix(".app") else {
            if !isPackage(name: name) { folders.append(folder + "/" + name) }
            return
        }
        let info = folder + "/" + name + "/Contents/Info.plist"
        if let id = bundleID(ofApp: folder + "/" + name) {
            ids.append(id)
        } else {
            context.note(info, "Could not read the app's identity")
        }
    }
    for folder in folders where !Task.isCancelled { ids += bundleIDs(inAppsOf: folder, context: context) }
    return ids
}

/// The app's bundle ID, in lower case.
func bundleID(ofApp app: String) -> String? {
    (readPropertyList(app + "/Contents/Info.plist", limit: 4 << 20)?["CFBundleIdentifier"] as? String)?.lowercased()
}

/// The entries of the folders whose name is a bundle ID, each with that ID in lower case. Apple's own are left out.
func appDataEntries(in folders: [String], context: ScanContext) -> [(id: String, path: String)] {
    var found: [(id: String, path: String)] = []
    for folder in folders {
        context.walkRules().entries(of: folder) { entry in
            guard entry.kind == .file || entry.kind == .directory, !entry.isMountPoint, !entry.isPlaceholder else { return }
            let name = String(cString: entry.name)
            // Apple's ID can follow a prefix of its own, as in `groups.com.apple.podcasts`.
            guard let id = LeftoverDetector.bundleID(of: name)?.lowercased(),
                  !id.hasPrefix("com.apple."), !id.contains(".com.apple.") else { return }
            found.append((id, folder + "/" + name))
        }
    }
    return found
}

/// The installed ID that covers `id`: the ID itself, or the longest installed one it starts with, as `com.example.app`
/// covers `com.example.app.helper`. Nil when no installed app has such an ID.
func coveringID(of id: String, among installed: Set<String>) -> String? {
    var known = id[...]
    while !installed.contains(String(known)) {
        guard let dot = known.lastIndex(of: ".") else { return nil }
        known = known[..<dot]
    }
    return String(known)
}
