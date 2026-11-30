import Foundation
import Testing
@testable import HDJanitorCore

struct DisplayPathTests {
    let home = URL(filePath: "/Users/me")

    @Test(arguments: [
        ("/Users/me", "~"),
        ("/Users/me/Library/Caches", "~/Library/Caches"),
        ("/Users/me/Documents/", "~/Documents"),
        ("/Users/meow/file", "/Users/meow/file"),
        ("/Library/Caches", "/Library/Caches"),
        ("/", "/"),
    ])
    func homeIsShownAsATilde(path: String, shown: String) {
        #expect(displayPath(URL(filePath: path), home: home) == shown)
    }

    @Test(arguments: [
        ("plain name.txt", "plain name.txt"),
        ("bell\u{7}here", "bell\\u{7}here"),
        ("line\nbreak", "line\\u{a}break"),
        ("flip\u{202E}txt.exe", "flip\\u{202e}txt.exe"),
        ("wide\u{3000}space", "wide\\u{3000}space"),
        ("café 日本", "café 日本"),
    ])
    func charactersThatDoNotPrintAreEscaped(text: String, shown: String) {
        #expect(sanitized(text) == shown)
    }
}
