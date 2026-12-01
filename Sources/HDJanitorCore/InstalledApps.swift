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

/// The bundle IDs, in lower case, of the apps in the folder and in the folders inside it.
func bundleIDs(inAppsOf folder: String, context: ScanContext) -> Set<String> {
    var ids: Set<String> = []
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
        if let id = readPropertyList(info, limit: 4 << 20)?["CFBundleIdentifier"] as? String {
            ids.insert(id.lowercased())
        } else {
            context.note(info, "Could not read the app's identity")
        }
    }
    for folder in folders where !Task.isCancelled { ids.formUnion(bundleIDs(inAppsOf: folder, context: context)) }
    return ids
}
