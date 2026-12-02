import Foundation
import MeshCoreKit
import MeshMacAdapter
import SpecKit
import Testing

/// Runs one row of a `Specs/codec/*.md` table: decodes `hex` and compares the result with `meaning`,
/// then re-encodes the decoded frame and compares it with `hex`.
private let codecDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // AcceptanceTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // repo root
    .appending(path: "Specs/codec")

@MainActor
func runCodecRow(file: String, line: Int) async {
    let url = codecDirectory.appending(path: file)
    let here = SourceLocation(fileID: "Specs/\(file)", filePath: url.path, line: max(line, 1), column: 1)
    guard let text = try? String(contentsOf: url, encoding: .utf8) else {
        Issue.record("cannot read \(url.path)", sourceLocation: here)
        return
    }
    guard let row = MarkdownTable.rows(text).first(where: { $0.line == line }) else {
        Issue.record("no table row at line \(line) of \(file): the generated tests are stale, rebuild", sourceLocation: here)
        return
    }
    guard let bytes = parseHex(row["hex"]) else {
        Issue.record("hex column is not valid hex: \(row["hex"])", sourceLocation: here)
        return
    }

    let actualMeaning: String
    let reencoded: Data
    do {
        if file == "reactions.md", ["channel text", "direct text"].contains(row["direction"]) {
            runReactionTextRow(row: row, bytes: bytes, file: file, line: line, here: here)
            return
        }
        switch row["direction"] {
        case "app→radio":
            let command = try FrameCodec.decodeCommand(bytes)
            actualMeaning = FrameMeaning.describe(command)
            reencoded = FrameCodec.encode(command)
        case "radio→app":
            let frame = try FrameCodec.decodeRadioFrame(bytes)
            actualMeaning = FrameMeaning.describe(frame)
            reencoded = FrameCodec.encode(frame)
        case "region code":
            runRegionCodeRow(row: row, bytes: bytes, file: file, line: line, here: here)
            return
        case "channel text":
            runChannelTextRow(row: row, bytes: bytes, file: file, line: line, here: here)
            return
        case "reaction code":
            runReactionCodeRow(row: row, bytes: bytes, file: file, line: line, here: here)
            return
        case "on air":
            let packet = try FrameCodec.decodePacket(bytes)
            actualMeaning = FrameMeaning.describe(packet)
            reencoded = FrameCodec.encode(packet)
        default:
            Issue.record("direction must be app→radio, radio→app or on air: \(row["direction"])", sourceLocation: here)
            return
        }
    } catch {
        Issue.record("\(file):\(line): \(row["case"]): cannot decode: \(error)", sourceLocation: here)
        return
    }

    let expected = Comparator.cells(row["meaning"])
    let actual = Comparator.cells(actualMeaning)
    if expected != actual {
        let diff = Comparator.diff(expected: expected, actual: actual)
        Issue.record(
            "\(file):\(line): \(row["case"]): meaning does not match (- expected, + actual):\n\(diff)",
            sourceLocation: here)
    }
    if reencoded != bytes {
        Issue.record(
            "\(file):\(line): \(row["case"]): re-encoding differs\n- \(row["hex"])\n+ \(hexString(reencoded))",
            sourceLocation: here)
    }
}

/// `channel_text  secret=<hex>  timestamp=<n>  "<text>"`: encrypt `meaning` and compare with `hex`, then
/// decrypt `hex` (MAC checked) and compare with `meaning`.
private func runChannelTextRow(row: MarkdownTable.Row, bytes: Data, file: String, line: Int, here: SourceLocation) {
    let cells = Comparator.cells(row["meaning"])
    func field(_ key: String) -> String? {
        cells.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
    }
    let secretHex = field("secret") ?? ""
    let secretSpaced = stride(from: 0, to: secretHex.count, by: 2).map { offset -> String in
        let start = secretHex.index(secretHex.startIndex, offsetBy: offset)
        return String(secretHex[start..<secretHex.index(start, offsetBy: 2, limitedBy: secretHex.endIndex)!])
    }.joined(separator: " ")
    guard cells.count == 4, cells[0] == "channel_text", let secret = parseHex(secretSpaced),
          let timestamp = field("timestamp").flatMap(UInt32.init),
          cells[3].count >= 2, cells[3].hasPrefix("\""), cells[3].hasSuffix("\"")
    else {
        Issue.record("\(file):\(line): meaning must be channel_text  secret=<hex>  timestamp=<n>  \"<text>\"", sourceLocation: here)
        return
    }
    let text = String(cells[3].dropFirst().dropLast())
    let encrypted = ChannelCrypto.encrypt(secret: secret, timestamp: timestamp, text: text)
    if encrypted != bytes {
        Issue.record(
            "\(file):\(line): \(row["case"]): encryption differs\n- \(row["hex"])\n+ \(hexString(encrypted))",
            sourceLocation: here)
    }
    let actual = ChannelCrypto.decrypt(secret: secret, payload: bytes)
        .map { "channel_text  secret=\(secretHex)  timestamp=\($0.timestamp)  \"\($0.text)\"" }
        ?? "not decrypted (channel hash or MAC mismatch)"
    if Comparator.cells(actual) != cells {
        let diff = Comparator.diff(expected: cells, actual: Comparator.cells(actual))
        let message = "\(file):\(line): \(row["case"]): decryption does not match (- expected, + actual):\n\(diff)"
        Issue.record(Comment(rawValue: message), sourceLocation: here)
    }
}

/// `reaction code  text="<t>"  timestamp=<n>  code=<c>`: `hex` must be the text + timestamp; the code is computed.
private func runReactionCodeRow(row: MarkdownTable.Row, bytes: Data, file: String, line: Int, here: SourceLocation) {
    let cells = Comparator.cells(row["meaning"])
    func field(_ key: String) -> String? { cells.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } }
    guard cells.first == "reaction code", let quoted = field("text"), quoted.count >= 2, quoted.hasPrefix("\""),
          quoted.hasSuffix("\""), let timestamp = field("timestamp").flatMap(UInt32.init)
    else {
        Issue.record("\(file):\(line): meaning must be reaction code  text=\"…\"  timestamp=<n>  code=<code>", sourceLocation: here)
        return
    }
    let text = String(quoted.dropFirst().dropLast())
    var input = Data(text.utf8)
    withUnsafeBytes(of: timestamp.littleEndian) { input.append(contentsOf: $0) }
    if input != bytes {
        Issue.record("\(file):\(line): \(row["case"]): hex is not text + timestamp\n- \(row["hex"])\n+ \(hexString(input))", sourceLocation: here)
    }
    let actual = "reaction code  text=\"\(text)\"  timestamp=\(timestamp)  code=\(Reactions.code(text: text, timestamp: timestamp))"
    if Comparator.cells(actual) != cells {
        let diff = Comparator.diff(expected: cells, actual: Comparator.cells(actual))
        Issue.record(Comment(rawValue: "\(file):\(line): \(row["case"]): reaction code differs (- expected, + actual):\n\(diff)"), sourceLocation: here)
    }
}

/// A received message's text (`hex`, UTF-8) read as a reaction: `reaction  emoji=…  [to=…]  code=…` or `not a reaction`.
private func runReactionTextRow(row: MarkdownTable.Row, bytes: Data, file: String, line: Int, here: SourceLocation) {
    guard let text = String(data: bytes, encoding: .utf8) else {
        Issue.record("\(file):\(line): hex is not UTF-8", sourceLocation: here)
        return
    }
    let actual = Reactions.parse(text, inChannel: row["direction"] == "channel text").map {
        "reaction  emoji=\($0.emoji)  " + ($0.to.map { "to=\($0)  " } ?? "") + "code=\($0.code)"
    } ?? "not a reaction"
    let expected = Comparator.cells(row["meaning"])
    if Comparator.cells(actual) != expected {
        let diff = Comparator.diff(expected: expected, actual: Comparator.cells(actual))
        Issue.record(Comment(rawValue: "\(file):\(line): \(row["case"]): reading differs (- expected, + actual):\n\(diff)"), sourceLocation: here)
    }
}

/// `region  name=<n>  key=<hex>  type=<t>  code=0x<hex>`: compute key and code from name, type and the payload.
private func runRegionCodeRow(row: MarkdownTable.Row, bytes: Data, file: String, line: Int, here: SourceLocation) {
    let cells = Comparator.cells(row["meaning"])
    func field(_ key: String) -> String? { cells.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } }
    guard cells.first == "region", let name = field("name"), let type = field("type").flatMap(UInt8.init) else {
        Issue.record("\(file):\(line): meaning must be region  name=…  key=…  type=…  code=0x…", sourceLocation: here)
        return
    }
    let key = RegionScope.key(name)
    let code = RegionScope.code(key: key, payloadType: type, payload: bytes)
    let actual = "region  name=\(name)  key=\(key.map { String(format: "%02x", $0) }.joined())  type=\(type)  code=0x\(String(format: "%04x", code))"
    if Comparator.cells(actual) != cells {
        let diff = Comparator.diff(expected: cells, actual: Comparator.cells(actual))
        Issue.record(Comment(rawValue: "\(file):\(line): \(row["case"]): region code differs (- expected, + actual):\n\(diff)"), sourceLocation: here)
    }
}

private func parseHex(_ text: String) -> Data? {
    var data = Data()
    for token in text.split(separator: " ") {
        guard token.count == 2, let byte = UInt8(token, radix: 16) else { return nil }
        data.append(byte)
    }
    return data
}

private func hexString(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined(separator: " ") }
