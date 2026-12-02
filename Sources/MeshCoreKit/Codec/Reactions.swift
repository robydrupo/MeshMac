import CryptoKit
import Foundation

/// Reactions: plain text messages in the convention shared by MeshCore One, MeshCore Open and PommeCore
/// (https://github.com/Avi0n/MeshCoreOne/blob/main/docs/Reactions.md). Not part of the MeshCore protocol.
public enum Reactions {
    /// A received text read as a reaction.
    public struct Parsed: Sendable, Equatable {
        public let emoji: String
        /// Sender of the target message (channel reactions only).
        public let to: String?
        /// Code of the target message (lowercase).
        public let code: String
    }

    static let alphabet = Array("0123456789abcdefghjkmnpqrstvwxyz")

    /// The target's code: SHA-256(UTF-8 text + sender timestamp, 4 bytes LE), first 5 bytes, Crockford Base32.
    public static func code(text: String, timestamp: UInt32) -> String {
        var data = Data(text.utf8)
        withUnsafeBytes(of: timestamp.littleEndian) { data.append(contentsOf: $0) }
        return code(hashing: data)
    }

    /// The code of already concatenated input (text bytes + timestamp).
    public static func code(hashing data: Data) -> String {
        let bits = SHA256.hash(data: data).prefix(5).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return String(stride(from: 35, through: 0, by: -5).map { alphabet[Int((bits >> UInt64($0)) & 0x1F)] })
    }

    /// The text to send: `@[<to>]<emoji>\n<code>` in a channel, `<emoji>\n<code>` in a direct message.
    public static func text(emoji: String, to: String?, code: String) -> String {
        if let to { "@[\(to)]\(emoji)\n\(code)" } else { "\(emoji)\n\(code)" }
    }

    /// Reads a received text as a reaction; nil = an ordinary message.
    public static func parse(_ text: String, inChannel: Bool) -> Parsed? {
        guard let newline = text.lastIndex(of: "\n") else { return nil }
        let code = text[text.index(after: newline)...].lowercased()
        guard code.count == 8, code.allSatisfy({ alphabet.contains($0) }) else { return nil }
        let head = String(text[..<newline])
        var emoji = head, to: String?
        if inChannel {
            if head.hasPrefix("@["), let close = head.firstIndex(of: "]") {  // @[name]emoji
                to = String(head[head.index(head.startIndex, offsetBy: 2)..<close])
                emoji = String(head[head.index(after: close)...])
            } else if head.hasSuffix("]"), let open = head.range(of: "@[", options: .backwards) {  // emoji@[name] (older apps)
                to = String(head[open.upperBound..<head.index(before: head.endIndex)])
                emoji = String(head[..<open.lowerBound])
            } else {
                return nil
            }
            guard let to, !to.isEmpty else { return nil }
        }
        guard isSingleEmoji(emoji) else { return nil }
        return Parsed(emoji: emoji, to: to, code: code)
    }

    /// One grapheme that is an emoji (not a letter, digit or punctuation).
    static func isSingleEmoji(_ text: String) -> Bool {
        guard text.count == 1, let first = text.unicodeScalars.first else { return false }
        return first.properties.isEmojiPresentation
            || text.unicodeScalars.contains { $0.value == 0xFE0F || $0.value == 0x20E3 }
            || (first.properties.isEmoji && first.value >= 0x2000)
    }
}
