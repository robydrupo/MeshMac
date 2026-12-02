import Foundation

/// How a group chat shows senders, following common group-chat practice: a stable colour and initials per
/// person, and consecutive messages from the same person grouped. Pure functions, no state.
public enum ChatPresentation {
    /// How many sender colours the UI offers.
    public static let paletteSize = 8
    /// Messages from the same sender closer than this are grouped (name and avatar shown once).
    public static let groupingWindow: TimeInterval = 5 * 60

    /// A colour index that is the same for a name on every launch (FNV-1a; Swift's `hashValue` changes per run).
    public static func colorIndex(for name: String) -> Int {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in name.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return Int(hash % UInt64(paletteSize))
    }

    /// Up to two letters from the name's words, or its first emoji when the name starts with one.
    public static func initials(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if let first = trimmed.first, first.unicodeScalars.first?.properties.isEmojiPresentation == true { return String(first) }
        let words = trimmed.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" }).filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? (trimmed.first.map { String($0) } ?? "?") : letters.joined()
    }

    /// True when `message` continues `previous`: both received from the same sender within the grouping window.
    public static func continues(_ message: ChatMessage, after previous: ChatMessage?) -> Bool {
        guard let previous, case .incoming(let sender) = message.direction, case .incoming(let earlier) = previous.direction,
              sender == earlier
        else { return false }
        guard let a = previous.receivedAt ?? previous.sentAt, let b = message.receivedAt ?? message.sentAt else { return false }
        return b.timeIntervalSince(a) < groupingWindow
    }
}
