import Foundation
import SpecKit

// Usage: AcceptanceTestGen <scenarios dir> <codec dir> <output .swift file>
let arguments = CommandLine.arguments
guard arguments.count == 4 else {
    FileHandle.standardError.write(Data("usage: AcceptanceTestGen <scenarios dir> <codec dir> <output file>\n".utf8))
    exit(2)
}

func files(in path: String, withExtension ext: String) throws -> [AcceptanceTestSource.File] {
    let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)) ?? []
    return try urls
        .filter { $0.pathExtension == ext }
        .map { AcceptanceTestSource.File(name: $0.lastPathComponent, text: try String(contentsOf: $0, encoding: .utf8)) }
}

let source = AcceptanceTestSource.generate(
    files: try files(in: arguments[1], withExtension: "scenario"),
    codecFiles: try files(in: arguments[2], withExtension: "md"))
try source.write(to: URL(fileURLWithPath: arguments[3]), atomically: true, encoding: .utf8)
