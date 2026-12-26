import Foundation

/// Paths are untrusted text: every character that does not print is shown as an escape.
public func sanitized(_ text: String) -> String {
    var result = ""
    for scalar in text.unicodeScalars {
        switch scalar.properties.generalCategory {
        case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator:
            result += "\\u{\(String(scalar.value, radix: 16))}"
        case .spaceSeparator where scalar != " ":
            result += "\\u{\(String(scalar.value, radix: 16))}"
        default:
            result.unicodeScalars.append(scalar)
        }
    }
    return result
}

/// The path for display: sanitized, with the home folder shown as `~`.
public func displayPath(_ url: URL, home: URL = .homeDirectory) -> String {
    let path = url.path(percentEncoded: false).trimmingSuffix("/")
    let homePath = home.path(percentEncoded: false).trimmingSuffix("/")
    if path == homePath { return "~" }
    if path.hasPrefix(homePath + "/") { return sanitized("~" + path.dropFirst(homePath.count)) }
    return sanitized(path.isEmpty ? "/" : path)
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        count > 1 && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
