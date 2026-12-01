import Foundation
import HDJanitorCore

/// A folder of the Time Machine table, or a group of folders inside one top-level folder.
struct TimeMachineRow: Identifiable, Equatable {
    let id: String
    /// The folder, or every folder of a group.
    let paths: [String]
    let location: String
    let status: BackupStatus
    /// Nil while it is measured, and for what cannot be measured.
    let size: Int64?
    let sizeText: String
    /// The folders of a group. Empty for a folder.
    var children: [TimeMachineRow] = []

    /// Keeps a folder without a size sortable.
    var sortSize: Int64 { size ?? -1 }
    var statusTitle: String { status.title }

    /// `size` is nil while the folder is measured, and holds nil when it cannot be.
    init(path: String, status: BackupStatus, size: Int64??) {
        id = path
        paths = [path]
        location = displayPath(URL(filePath: path))
        self.status = status
        self.size = size ?? nil
        sizeText = switch size {
        case .none: "Calculating…"
        case .some(.none): "—"
        case .some(.some(let bytes)): bytes.formatted(.byteCount(style: .file))
        }
    }

    init(groupIn folder: String, _ children: [TimeMachineRow]) {
        id = "group:" + folder
        paths = children.flatMap(\.paths)
        location = "\(children.count.formatted()) folders inside \(displayPath(URL(filePath: folder)))"
        status = children.contains { $0.status == .excluded } ? .excluded : .missing
        let sizes = children.compactMap(\.size)
        size = sizes.isEmpty ? nil : sizes.reduce(0, +)
        sizeText = size?.formatted(.byteCount(style: .file)) ?? children.first?.sizeText ?? ""
        self.children = children
    }
}
