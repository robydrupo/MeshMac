import Foundation
import MeshCoreKit
import Observation

/// Connection status shown to the user.
public enum ConnectionState: Sendable, Equatable {
    case disconnected
    case connecting(String)
    case connected(String)
    case reconnecting(String)
}

extension ConnectionState {
    /// Text shown to the user (and printed by the `status` projection).
    public var text: String {
        switch self {
        case .disconnected: "Disconnected"
        case .connecting(let name): "Connecting to \(name)…"
        case .connected(let name): "Connected to \(name)"
        case .reconnecting(let name): "Reconnecting to \(name)…"
        }
    }

    /// The state without the radio's name, for the diagnostic log.
    var logName: String {
        switch self {
        case .disconnected: "disconnected"
        case .connecting: "connecting"
        case .connected: "connected"
        case .reconnecting: "reconnecting"
        }
    }

    public var isConnected: Bool {
        if case .connected = self { true } else { false }
    }
}

/// A conversation: a direct chat with a contact, or a channel slot.
public enum ChatID: Sendable, Hashable {
    case contact(String)
    case channel(UInt8)

    /// Slot 0 is the Public channel (firmware MyMesh.cpp:1002).
    public static let publicChannel = ChatID.channel(0)

    public var isChannel: Bool { if case .channel = self { true } else { false } }
}

/// A channel slot in use on the radio. The key is not here: it stays inside the Store, in memory only.
public struct ChannelSlot: Sendable, Equatable, Identifiable {
    public var index: UInt8
    public var name: String
    public var id: UInt8 { index }
}

public enum DeliveryStatus: Sendable, Equatable {
    /// Handed to the radio, its answer not in yet.
    case sending
    case sent
    case delivered
    case notSent(reason: String)
    /// The radio got it but its answer was lost (link dropped, no answer): it may have gone out.
    case unconfirmed(reason: String)
}

public struct ChatMessage: Sendable, Equatable, Identifiable {
    /// Identifies the message while it is updated (send result, reactions). Not stored.
    public var id = UUID()
    public enum Direction: Sendable, Equatable {
        case outgoing(DeliveryStatus)
        case incoming(sender: String)

        /// Mine, and the link dropped before the radio's answer.
        public var isUnconfirmed: Bool {
            if case .outgoing(.unconfirmed) = self { true } else { false }
        }
    }

    public var direction: Direction
    public var text: String
    /// Ack codes the radio expects for this message, one per attempt (direct messages only). Any of them = delivered.
    public var expectedAcks: [UInt32] = []
    /// How many times I sent it (direct messages: a resend is the next attempt).
    public var attempts = 1
    /// When the radio's timeout for the delivery ack ends (direct messages only; the radio tells nothing then).
    public var ackDeadline: Date?
    /// For my public messages: how to recognise copies passed on by repeaters.
    public var echo: Echo?
    /// For incoming messages: how it reached me.
    public var details: MessageDetails?
    /// When it was sent: the sender's timestamp (received) or my send time (mine).
    public var sentAt: Date?
    /// When my radio's message reached the app (received messages).
    public var receivedAt: Date?
    /// Reactions to this message, in order of arrival.
    public var reactions: [Reaction] = []
    /// This message is a reaction whose target is not in the chat (shown as a note; moves when the target arrives).
    public var pendingReaction: Reactions.Parsed?

    public init(
        direction: Direction, text: String, echo: Echo? = nil, details: MessageDetails? = nil
    ) {
        self.direction = direction
        self.text = text
        self.echo = echo
        self.details = details
    }
}

/// A reaction to a message (Specs/codec/reactions.md). `sender` nil = mine.
public struct Reaction: Sendable, Equatable {
    public var emoji: String
    public var sender: String?

    public init(emoji: String, sender: String?) {
        self.emoji = emoji
        self.sender = sender
    }
}

/// How an incoming message reached me (firmware MyMesh.cpp:440-460, 548-565). In memory only.
public struct MessageDetails: Sendable, Equatable {
    /// Hops travelled; nil = it came over a known (direct) route (path_len 0xFF).
    public var hops: Int?
    public var snr: Double?
    /// IDs on the packet's path, sender side first (channel messages whose packet was heard).
    public var path: [Data] = []
    /// Last ID on the packet's path: the repeater I heard it from.
    public var lastHop: Data? { path.last }
    /// The packet's payload (channel messages), to find every copy of it heard.
    public var packetKey: Data?

    public init(hops: Int?, snr: Double?, path: [Data] = [], packetKey: Data? = nil) {
        self.hops = hops
        self.snr = snr
        self.path = path
        self.packetKey = packetKey
    }
}

/// One copy of a flood message my radio heard: the IDs on its path (sender side first) and its SNR. Memory only.
public struct MessageCopy: Sendable, Equatable, Hashable {
    public var path: [Data]
    public var snr: Double
}

/// The copies heard through one repeater my radio heard directly (`lastHop` nil = straight from the sender).
public struct MessageCopyGroup: Sendable, Equatable {
    public var lastHop: Data?
    public var copies: [MessageCopy]
}

/// The repeaters a packet came through, sender to me, matched to my contacts. In memory only.
public struct PathView: Sendable, Equatable {
    public struct Hop: Sendable, Equatable {
        public var id: Data
        /// Contacts with this ID (repeaters and room servers): none = unknown, several = shared.
        public var candidates: [Contact]
        /// Where the map puts it: the only candidate with a position, or the one closest to the previous hop.
        public var placed: Contact?
        public var label: String { PathView.label(names: candidates.map(\.name), id: id) }
        /// One short line: a shared ID shows its first name and how many others share it (`Rocca +2?`).
        public var shortLabel: String { PathView.label(names: candidates.map(\.name), id: id, short: true) }
    }

    /// The other end: the sender of a message, or the contact a route of mine leads to (`outward`).
    public var sender: String?
    public var senderPosition: (lat: Double, lon: Double)?
    /// In order of travel: sender side first, or my side first when `outward`.
    public var hops: [Hop]
    public var myPosition: (lat: Double, lon: Double)?
    /// A route of mine to `sender` (my radio's saved route), not a path that reached me.
    public var outward = false

    /// A repeater ID as a name, the one wording used everywhere: `?<hex>` when no contact has it, the name when one
    /// does, `A or B?` when several share it (short: `A +1?`, the first name and how many others).
    static func label(names: [String], id: Data, short: Bool = false) -> String {
        let names = names.sorted()
        switch names.count {
        case 0: return "?" + id.hexString
        case 1: return names[0]
        default: return short ? "\(names[0]) +\(names.count - 1)?" : names.joined(separator: " or ") + "?"
        }
    }

    public static func == (a: PathView, b: PathView) -> Bool {
        a.sender == b.sender && a.outward == b.outward && a.hops == b.hops && a.senderPosition?.lat == b.senderPosition?.lat
            && a.senderPosition?.lon == b.senderPosition?.lon && a.myPosition?.lat == b.myPosition?.lat
            && a.myPosition?.lon == b.myPosition?.lon
    }
}

/// Copies of one of my public messages heard back from repeaters. In memory only.
public struct Echo: Sendable, Equatable {
    /// The encrypted payload the message went on air with (ChannelCrypto).
    public var payload: Data
    public var sentAt: Date
    /// First path entry of each distinct copy heard: the repeater that heard me directly.
    public var firstHops: [Data] = []

    /// After this long without a copy, the message shows "no repeat heard". A repeater waits up to ~2.5x the
    /// packet's airtime before passing it on (simple_repeater/MyMesh.cpp:547-549): a couple of seconds.
    public static let wait: TimeInterval = 60
}

/// One of my direct messages with no delivery ack after the radio's timeout.
public struct NotConfirmed: Sendable, Equatable {
    /// The contact who wrote after it, if any.
    public var repliedAfter: String?
}

/// What the user sees about repeats of one of my public messages.
public enum RepeatStatus: Sendable, Equatable {
    case waiting
    case noneHeard
    /// One label per repeater that heard me: a name, `A or B?` when the short ID is shared, or
    /// `an unknown repeater`. Sorted.
    case repeatedBy([String])
}

/// One frame exchanged with the radio. Kept in memory only, never written to disk.
public struct FrameLogEntry: Sendable, Equatable, Identifiable {
    public var id: Int
    public var date: Date
    public var direction: FrameDirection
    public var bytes: Data
    /// Frame name, e.g. `SELF_INFO (0x05)`, or the code when unknown.
    public var name: String
    /// Decoded fields in the `Specs/codec` vocabulary, or why decoding failed.
    public var meaning: String

    public var hex: String { bytes.map { String(format: "%02x", $0) }.joined(separator: " ") }
}

/// What the radio has been hearing, at a given moment. In memory only.
public struct Reception: Sendable, Equatable {
    /// Packets heard in the last `Reception.window`.
    public var recentPackets: Int
    /// Seconds since the last packet heard and its SNR; nil if none since connecting.
    public var lastPacket: (secondsAgo: Int, snr: Double)?
    /// User-facing warnings (radio settings, long silence).
    public var warnings: [String]

    /// Window for `recentPackets`.
    public static let window: TimeInterval = 10 * 60
    /// Silence before warning. A quiet mesh can stay silent a long time (repeaters flood-advert every 47 h by
    /// default, companions only on demand), so this is generous.
    public static let silenceWarning: TimeInterval = 60 * 60

    public static func == (a: Reception, b: Reception) -> Bool {
        a.recentPackets == b.recentPackets && a.lastPacket?.secondsAgo == b.lastPacket?.secondsAgo
            && a.lastPacket?.snr == b.lastPacket?.snr && a.warnings == b.warnings
    }
}

/// A repeater heard directly (last ID of flood packets, or its own zero-hop advert), last hour.
public struct DirectRepeater: Sendable, Equatable {
    public var label: String
    public var packets: Int
    public var averageSNR: Double
}

/// A node heard since connecting, at the fewest hops it was heard with.
/// A node on the map (memory only).
public struct MapNode: Sendable, Equatable, Identifiable {
    public var key: Data
    public var name: String
    public var type: ContactType
    public var latitude: Double
    public var longitude: Double
    /// Fewest hops heard at since connecting; nil = not heard since connecting.
    public var hops: Int?
    public var lastHeardSecondsAgo: Int?
    public var id: Data { key }
}

public struct FarNode: Sendable, Equatable {
    public enum Kind: String, Sendable { case advert, message }
    public var name: String
    public var hops: Int
    public var kilometres: Int?
    public var kind: Kind
}

/// One packet heard, decoded for people.
public struct PacketSummary: Sendable, Equatable, Identifiable {
    public var id: Int
    public var date: Date
    public var snr: Double
    /// e.g. `channel message`
    public var kind: String
    /// `flood`, `scoped flood`, `zero-hop`, `direct`, `scoped direct`
    public var route: String
    /// `via A › B` for flood packets, `n hops left` for direct ones, nil when none.
    public var path: String?
    /// e.g. `Public  copy of my message`, `from Sole`, `to me`
    public var details: String?
    /// 2, 3, … for repeated copies of the same packet.
    public var copy: Int?

    /// The `packets` line: parts separated by two spaces.
    public var text: String {
        [kind, route, path, details, copy.map { "copy \($0)" }].compactMap { $0 }.joined(separator: "  ")
    }
}

/// My airtime and the channel's, from the radio's own counters.
public struct AirtimeReport: Sendable, Equatable {
    /// Minutes covered (60, or since connecting if shorter).
    public var minutes: Int
    public var myAirSeconds: Int
    public var myPercent: Double
    public var channelBusyPercent: Double
    public var noiseFloor: Int
    /// 10 when the whole channel lies in 869.4-869.65 MHz (ERC 70-03 Annex 1 band h1.7), else nil.
    public var limitPercent: Double?
}

/// How the noise floor compares with a quiet receiver (~-120 dBm at 62.5 kHz: thermal noise -174 dBm/Hz over
/// the bandwidth plus ~6 dB receiver noise).
public enum NoiseRating: String, Sendable {
    case good, ok, poor

    public init(noiseFloor: Int) {
        self = noiseFloor <= -113 ? .good : noiseFloor <= -103 ? .ok : .poor
    }
}

/// Live readings of the spot finder.
public struct SpotFinderReport: Sendable, Equatable {
    public var noiseFloor: Int?
    /// Strongest repeater heard directly in the last 5 minutes: label and its latest SNR.
    public var best: (label: String, snr: Double)?
    public var repeatersHeard: Int
    /// Every repeater heard directly in the last 5 minutes: latest SNR and the first one since the finder opened.
    public var repeaters: [(label: String, snr: Double, firstSNR: Double?)] = []
    public var received: Int
    public var errors: Int

    /// About -10 dB: the weakest SF8 signal that can be decoded (Semtech typical).
    public static let decodeLimit = -10.0
    public var margin: Double? { best.map { $0.snr - Self.decodeLimit } }

    public static func == (a: Self, b: Self) -> Bool {
        a.noiseFloor == b.noiseFloor && a.best?.label == b.best?.label && a.best?.snr == b.best?.snr
            && a.repeatersHeard == b.repeatersHeard && a.received == b.received && a.errors == b.errors
    }
}

/// The state of the last ping.
public enum PingStatus: Sendable, Equatable {
    case cannotPing(String)
    /// A message's path that can't be pinged, and why.
    case cannotPingRoute(String)
    case waiting(String)
    case noAnswer(String)
    /// Round trip in seconds; one line per hop: from, to, SNR, and whether it is the weakest link (marked only when
    /// the ping went through more than one repeater).
    case answered(String, roundTrip: Double, hops: [(from: String, to: String, snr: Double, weakest: Bool)])

    public static func == (a: Self, b: Self) -> Bool {
        switch (a, b) {
        case (.cannotPing(let x), .cannotPing(let y)), (.cannotPingRoute(let x), .cannotPingRoute(let y)),
             (.waiting(let x), .waiting(let y)), (.noAnswer(let x), .noAnswer(let y)): x == y
        case (.answered(let x, let t, let h), .answered(let y, let u, let k)):
            x == y && t == u && h.map { "\($0.from)\($0.to)\($0.snr)\($0.weakest)" } == k.map { "\($0.from)\($0.to)\($0.snr)\($0.weakest)" }
        default: false
        }
    }
}

/// Finding the weak link of a ping that got no answer: shorter pieces of its route, one repeater further each time.
public struct WeakLinkReport: Sendable, Equatable {
    public enum PieceState: Sendable, Equatable {
        case waiting
        case answered(lowestSNR: Double)
        case noAnswer
    }
    public enum Verdict: Sendable, Equatable {
        /// The first piece without an answer: between the last that answered (or "me") and its farthest repeater.
        case between(String, String)
        /// Every shorter piece answered: the last link, or a one-off loss.
        case lastOrOneOff(String, String)
    }
    /// Each piece by its farthest repeater.
    public var pieces: [(name: String, state: PieceState)]
    public var verdict: Verdict?

    public static func == (a: Self, b: Self) -> Bool {
        a.verdict == b.verdict && a.pieces.map(\.name) == b.pieces.map(\.name) && a.pieces.map(\.state) == b.pieces.map(\.state)
    }
}

/// A finished ping, for comparing: the target and its lowest SNR (nil = no answer).
public struct PingResult: Sendable, Equatable {
    public var target: String
    public var lowestSNR: Double?
}

/// The noise floor as shown to the user, corrected for a built-in receive amplifier when the board has one.
public struct NoiseReading: Sendable, Equatable {
    public var reported: Int
    /// Estimated value at the antenna (reported minus the amplifier gain), when the board has an amplifier.
    public var atAntenna: Int?
    public var rating: NoiseRating { NoiseRating(noiseFloor: atAntenna ?? reported) }

    /// Heltec V4 boards ("Heltec V4 …", "Heltec V4.3 …") have a low-noise amplifier of roughly 17-20 dB in front of
    /// the radio chip that the firmware does not subtract (HeltecV4Board.cpp:58-63, LoRaFEMControl.cpp).
    public static func amplifierGain(model: String?) -> Int? {
        guard let model = model?.lowercased(), model.hasPrefix("heltec v4") else { return nil }
        return 18
    }

    public init(reported: Int, model: String?) {
        self.reported = reported
        atAntenna = Self.amplifierGain(model: model).map { reported - $0 }
    }
}

/// What a discovery found so far.
public enum DiscoveryStatus: Sendable, Equatable {
    case waiting
    case noAnswers
    /// By "they hear me" descending.
    case answers([DiscoveredRepeater])
}

public struct DiscoveredRepeater: Sendable, Equatable {
    public var label: String
    /// How well it heard my request, dB.
    public var theyHearMe: Double
    /// How well I heard its answer, dB.
    public var iHearThem: Double
}

/// A message time as shown to the user: `HH:mm` on the same day as `now`, else `d MMM HH:mm`.
public enum MessageTime {
    public static func text(_ date: Date, now: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.locale = locale
        formatter.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "d MMM HH:mm"
        return formatter.string(from: date)
    }
}

/// How long ago, as shown to the user: `just now`, `<n> min ago`, `<n> h ago`, `<n> days ago` (rounded down).
public enum Age {
    public static func text(seconds: Int) -> String {
        switch seconds {
        case ..<60: "just now"
        case ..<3600: "\(seconds / 60) min ago"
        case ..<86_400: "\(seconds / 3600) h ago"
        default: "\(seconds / 86_400) days ago"
        }
    }
}

/// Where the open chat's unread messages started when I came to it.
public struct NewMessagesMark: Sendable, Equatable {
    public var chat: ChatID
    public var firstMessage: UUID
    /// How many were unread then.
    public var count: Int
}
