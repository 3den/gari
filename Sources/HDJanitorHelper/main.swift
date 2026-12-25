import Foundation
import HDJanitorCore

// Started by `sudo` from the app for admin mode, so it runs as root. It reads one request per line from standard input
// and answers each on one line of standard output, until its input closes. It runs nothing it finds and starts no shell.

guard let home = Helper.ownersHome() else { exit(1) }
let helper = Helper(home: home)
let output = FileHandle.standardOutput

func answer(_ line: Data) {
    try? output.write(contentsOf: line + Data("\n".utf8))
}

answer(Data("ready".utf8))
while let line = readLine() {
    let response: HelperResponse
    if let request = try? JSONDecoder().decode(HelperRequest.self, from: Data(line.utf8)) {
        response = await helper.answer(request)
    } else {
        response = .failed(errno: EINVAL)
    }
    answer((try? JSONEncoder().encode(response)) ?? Data())
}
