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
    }

    public var direction: Direction
    public var text: String
    /// Ack code the radio expects for this message (direct messages only).
    public var expectedAck: UInt32?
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
        direction: Direction, text: String, expectedAck: UInt32? = nil, echo: Echo? = nil, details: MessageDetails? = nil
    ) {
        self.direction = direction
        self.text = text
        self.expectedAck = expectedAck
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
        public var label: String {
            switch candidates.count {
            case 0: "?" + id.map { String(format: "%02x", $0) }.joined()
            case 1: candidates[0].name
            default: candidates.map(\.name).sorted().joined(separator: " or ") + "?"
            }
        }
        /// One short line: a shared ID shows its first name and how many others share it (`Rocca +2?`).
        public var shortLabel: String { PathView.shortLabel(names: candidates.map(\.name).sorted(), id: id) }
    }

    public var sender: String?
    public var senderPosition: (lat: Double, lon: Double)?
    public var hops: [Hop]
    public var myPosition: (lat: Double, lon: Double)?

    static func shortLabel(names: [String], id: Data) -> String {
        switch names.count {
        case 0: "?" + id.map { String(format: "%02x", $0) }.joined()
        case 1: names[0]
        default: "\(names[0]) +\(names.count - 1)?"
        }
    }

    public static func == (a: PathView, b: PathView) -> Bool {
        a.sender == b.sender && a.hops == b.hops && a.senderPosition?.lat == b.senderPosition?.lat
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

/// Observable state for the UI. The only source of truth for views and printers.
/// Intents (`connect`, `send`, …) return immediately; their work runs in tracked tasks.
@MainActor
@Observable
public final class MeshStore {
    public private(set) var connection: ConnectionState = .disconnected {
        didSet {
            // The state only, never the radio's name.
            let state = switch connection {
            case .disconnected: "disconnected"
            case .connecting: "connecting"
            case .connected: "connected"
            case .reconnecting: "reconnecting"
            }
            if state != oldValue.logName { Diagnostics.app.notice("connection: \(state, privacy: .public)") }
        }
    }
    /// Radios found while scanning (Bluetooth names).
    public private(set) var devices: [String] = []
    public private(set) var device: DeviceInfo?
    public private(set) var contacts: [Contact] = []
    /// Channel slots in use, in slot order.
    public private(set) var channels: [ChannelSlot] = []
    public private(set) var chats: [ChatID: [ChatMessage]] = [:]
    public private(set) var openChat: ChatID?
    /// Channel slots whose whole history is kept on disk.
    public private(set) var keptChannels: Set<UInt8> = []
    /// Each channel's own region (slot → region name without "#"): my messages there go out with it, everything
    /// else with the radio's default region. Kept on this Mac; the radio only gets a temporary override per message.
    public private(set) var channelRegions: [UInt8: String] = [:]
    /// The channel each slot's chat belongs to, as last read from the radio (saved with the history).
    private var chatChannelNames: [UInt8: String] = [:]
    /// Incoming messages not yet seen, per chat (only chats with at least one). Memory only.
    public private(set) var unread: [ChatID: Int] = [:]
    public var totalUnread: Int { unread.values.reduce(0, +) }
    public private(set) var lastError: String?
    /// Raw frame log (newest last), capped at `frameLogLimit` entries.
    public private(set) var frameLog: [FrameLogEntry] = []
    /// Id the next logged frame will get.
    public private(set) var nextFrameLogID = 0
    public static let frameLogLimit = 1000

    /// Contacts whose name contains `text` (ignoring case and accents) and, if given, of `type`; sorted by name.
    public func contacts(matching text: String, type: ContactType?) -> [Contact] {
        contacts
            .filter { type == nil || $0.type == type }
            .filter { Self.name($0.name, matches: text) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Whether `name` contains `text`, ignoring case, accents and surrounding spaces; an empty text matches all.
    static func name(_ name: String, matches text: String) -> Bool {
        let query = text.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// For unit tests only: set the contact list without a radio.
    func setContactsForTesting(_ list: [Contact]) { contacts = list }

    /// The contact types present, in a fixed order, with how many of each.
    public var contactTypeCounts: [(type: ContactType, count: Int)] {
        ContactType.allCases.compactMap { type in
            let n = contacts.filter { $0.type == type }.count
            return n > 0 ? (type, n) : nil
        }
    }

    /// Contacts whose last advert was heard directly (0 hops).
    public var neighbours: [Contact] { contacts.filter(\.isNeighbour) }

    @ObservationIgnored private let client: MeshCoreClient
    @ObservationIgnored private let tracker: WorkTracker?
    /// The app's clock (injected by tests).
    @ObservationIgnored public let now: @MainActor () -> Date
    /// Radio clock minus app clock, measured at connection (GET_DEVICE_TIME).
    @ObservationIgnored private var radioClockOffset: TimeInterval = 0
    /// When the current connection started, for the silence warning.
    private var connectedAt: Date?
    /// Times of packets heard in the last `Reception.window`, oldest first.
    private var packetTimes: [Date] = []
    private var lastPacket: (date: Date, snr: Double)?
    /// Device to reconnect to after an unexpected disconnection.
    @ObservationIgnored private var lastDevice: String?
    @ObservationIgnored private var contactsLastModified: UInt32 = 0
    /// Packets heard in the last hour: type, SNR, and the repeater I heard it from (path ID), or the sender's
    /// key for a zero-hop advert. Memory only.
    @ObservationIgnored private var heardLog: [(date: Date, type: UInt8, snr: Double, relay: Data?, advertKey: Data?)] = []
    /// Fewest hops per node heard since connecting (key for adverts, name for messages). Memory only.
    private var nearestHops: [String: (hops: Int, kind: FarNode.Kind, key: Data?)] = [:]
    /// Group text packets heard recently (payload, path, ID size), to find how a channel message reached me.
    @ObservationIgnored private var recentGroupTexts: [(payload: Data, path: Data, hashSize: Int)] = []
    /// Every copy heard of the recent channel packets, by payload (oldest payload first in `copyOrder`).
    private var groupTextCopies: [Data: [MessageCopy]] = [:]
    @ObservationIgnored private var copyOrder: [Data] = []
    static let copiesKept = 256
    /// Channel keys by slot, to recognise copies of my messages. Memory only: never shown or stored.
    @ObservationIgnored private var channelSecrets: [UInt8: Data] = [:]
    /// Newest advert heard per public key: copies of one advert share its timestamp; the fewest hops wins.
    @ObservationIgnored private var heardAdverts: [Data: (timestamp: UInt32, hops: Int, snr: Double)] = [:]

    /// Public channel index (spec: channel slots; slot 0 is the public channel).
    static let publicChannelIndex: UInt8 = 0
    static let notConnectedReason = "radio not connected"

    @ObservationIgnored private let history: HistoryStorage?
    /// Messages older than this are deleted from the history (CLAUDE.md privacy exception).
    public static let historyRetention: TimeInterval = 30 * 24 * 60 * 60

    public init(
        client: MeshCoreClient, tracker: WorkTracker? = nil, history: HistoryStorage? = nil,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.client = client
        self.tracker = tracker
        self.history = history
        self.now = now
        loadHistory()
        Task { [weak self, client] in
            for await event in client.events {
                self?.handle(event)
                tracker?.end()
            }
        }
    }

    // MARK: Intents

    public func scan() {
        client.startScan()
    }

    public func connect(to name: String) {
        lastDevice = name
        connection = .connecting(name)
        run { store in
            try await store.connectNow(name)
        }
    }

    public func disconnect() {
        lastError = nil
        lastDevice = nil
        client.stopScan()
        client.disconnect()
        connection = .disconnected
    }

    public func open(_ chat: ChatID) {
        openChat = chat
        unread[chat] = nil
    }

    public func send(_ text: String) {
        guard let chat = openChat else { return }
        guard case .connected = connection else {
            append(ChatMessage(direction: .outgoing(.notSent(reason: Self.notConnectedReason)), text: text), to: chat)
            return
        }
        run { store in
            // In the chat from the start: if the link drops before the radio answers, the message may still have
            // gone out, and it must not vanish.
            let timestamp = await store.client.currentTimestamp()
            var message = ChatMessage(direction: .outgoing(.sending), text: text)
            message.sentAt = Date(timeIntervalSince1970: TimeInterval(timestamp))
            if case .channel(let index) = chat, let secret = store.channelSecrets[index], let name = store.device?.nodeName {
                // The radio sends "<node name>: <text>" (BaseChatMesh.cpp:523), encrypted with the channel key.
                message.echo = Echo(
                    payload: ChannelCrypto.encrypt(secret: secret, timestamp: timestamp, text: "\(name): \(text)"),
                    sentAt: store.now())
            }
            let id = message.id
            store.append(message, to: chat)
            do {
                switch chat {
                case .contact(let name):
                    guard let contact = store.contacts.first(where: { $0.name == name }) else {
                        store.update(id, in: chat) { $0.direction = .outgoing(.notSent(reason: "unknown contact")) }
                        return
                    }
                    let sent = try await store.client.sendText(to: contact.publicKey.prefix(6), text: text, timestamp: timestamp)
                    store.update(id, in: chat) { $0.direction = .outgoing(.sent); $0.expectedAck = sent.ack }
                case .channel(let index):
                    try await store.sendInChannel(index, text: text, timestamp: timestamp)
                    store.update(id, in: chat) { $0.direction = .outgoing(.sent) }
                }
            } catch ClientError.connectionLost {
                Diagnostics.app.error("message not confirmed: the link was lost while sending")
                store.update(id, in: chat) {
                    $0.direction = .outgoing(.unconfirmed(reason: "connection lost while sending, it may have gone out"))
                }
            } catch ClientError.timeout {
                Diagnostics.app.error("message not confirmed: the radio did not answer")
                store.update(id, in: chat) {
                    $0.direction = .outgoing(.unconfirmed(reason: "the radio did not answer, it may have gone out"))
                }
            } catch {
                store.update(id, in: chat) { $0.direction = .outgoing(.notSent(reason: "\(error)")) }
                throw error
            }
        }
    }

    /// Changes one message of a chat, found by id (indices move as messages arrive).
    private func update(_ id: UUID, in chat: ChatID, _ change: (inout ChatMessage) -> Void) {
        guard let index = chats[chat]?.firstIndex(where: { $0.id == id }) else { return }
        change(&chats[chat]![index])
        saveHistory()
    }

    // MARK: Reactions

    /// A received message: a reaction goes under its target (or becomes a note until the target arrives); an ordinary
    /// message is appended and collects the reactions that were waiting for it.
    private func receiveMessage(_ message: ChatMessage, in chat: ChatID) {
        guard case .incoming(let sender) = message.direction else { return }
        if let parsed = Reactions.parse(message.text, inChannel: chat.isChannel) {
            let reaction = Reaction(emoji: parsed.emoji, sender: sender)
            if let index = target(of: parsed, in: chat) {
                if !(chats[chat]?[index].reactions.contains(reaction) ?? false) { chats[chat]?[index].reactions.append(reaction) }
                saveHistory()
            } else if !(chats[chat] ?? []).contains(where: { $0.pendingReaction == parsed && $0.direction == message.direction }) {
                var note = message
                note.pendingReaction = parsed
                append(note, to: chat)
            }
            return
        }
        append(message, to: chat)
        // Reactions that arrived before this message.
        guard let messages = chats[chat], var newest = messages.last else { return }
        let code = reactionCode(of: newest), author = authorName(of: newest)
        var rest: [ChatMessage] = []
        for note in messages.dropLast() {
            if let parsed = note.pendingReaction, parsed.code == code, !chat.isChannel || parsed.to == author,
               case .incoming(let reactor) = note.direction {
                let reaction = Reaction(emoji: parsed.emoji, sender: reactor)
                if !newest.reactions.contains(reaction) { newest.reactions.append(reaction) }
            } else {
                rest.append(note)
            }
        }
        if rest.count < messages.count - 1 {
            chats[chat] = rest + [newest]
            saveHistory()
        }
    }

    /// The code reactions use for a message (its text and the sender's timestamp).
    func reactionCode(of message: ChatMessage) -> String? {
        guard message.pendingReaction == nil, let sentAt = message.sentAt else { return nil }
        return Reactions.code(text: message.text, timestamp: UInt32(clamping: Int(sentAt.timeIntervalSince1970)))
    }

    /// Who wrote a message, as channel reactions name it (my radio's name for mine).
    private func authorName(of message: ChatMessage) -> String? {
        switch message.direction {
        case .incoming(let sender): sender
        case .outgoing: device?.nodeName
        }
    }

    /// The newest message a reaction is for.
    private func target(of parsed: Reactions.Parsed, in chat: ChatID) -> Int? {
        chats[chat]?.indices.reversed().first { index in
            let message = chats[chat]![index]
            return reactionCode(of: message) == parsed.code && (!chat.isChannel || authorName(of: message) == parsed.to)
        }
    }

    /// Reacts to a message in the open chat (`sender` "me" = my own message): sends one short text message.
    public func react(to sender: String, text: String, emoji: String) {
        guard let chat = openChat, let messages = chats[chat],
              let index = messages.indices.reversed().first(where: { index in
                  let message = messages[index]
                  guard message.text == text, message.pendingReaction == nil else { return false }
                  switch message.direction {
                  case .incoming(let name): return name == sender
                  case .outgoing: return sender == "me"
                  }
              }),
              let code = reactionCode(of: messages[index])
        else { return }
        let wire = Reactions.text(emoji: emoji, to: chat.isChannel ? authorName(of: messages[index]) : nil, code: code)
        run { store in
            switch chat {
            case .contact(let name):
                guard let contact = store.contacts.first(where: { $0.name == name }) else { return }
                _ = try await store.client.sendText(to: contact.publicKey.prefix(6), text: wire)
            case .channel(let slot):
                try await store.client.sendChannelText(channel: slot, text: wire)
            }
            let mine = Reaction(emoji: emoji, sender: nil)
            if store.chats[chat]?.indices.contains(index) == true, !(store.chats[chat]![index].reactions.contains(mine)) {
                store.chats[chat]![index].reactions.append(mine)
                store.saveHistory()
            }
        }
    }

    public func clearFrameLog() {
        frameLog.removeAll()
    }

    public func sendAdvert(_ mode: AdvertMode) {
        run { store in
            try await store.client.sendSelfAdvert(mode)
            store.lastAdvert = (mode, store.now(), [])
        }
    }

    // MARK: Advert echoes

    /// My last advert and the copies of it heard (first path ID and hops of each). Memory only.
    private var lastAdvert: (mode: AdvertMode, sentAt: Date, copies: [(firstHop: Data, hops: Int)])?

    /// A copy of my own flood advert: my public key in clear (Mesh.cpp:404), reported before the radio drops it.
    private func matchAdvertEcho(_ raw: Data) {
        guard lastAdvert?.mode == .flood, let myKey = device?.publicKey,
              let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == MeshPacket.payloadTypeAdvert,
              packet.routeType == .flood || packet.routeType == .transportFlood, packet.pathLength.hops > 0,
              let advert = try? FrameCodec.decodeAdvert(packet.payload), Array(advert.publicKey) == myKey
        else { return }
        lastAdvert?.copies.append((packet.path.prefix(packet.pathLength.hashSize), packet.pathLength.hops))
    }

    /// `<zero-hop|flood> advert sent  <result>`, or nil if no advert was sent since launch.
    /// How long the advert status stays shown: a zero-hop note briefly, a flood result longer.
    public static let zeroHopStatusDuration: TimeInterval = 60
    public static let floodStatusDuration: TimeInterval = 10 * 60

    public func advertStatus(at date: Date) -> (mode: AdvertMode, sentAt: Date, result: String)? {
        guard let advert = lastAdvert else { return nil }
        let shownFor = advert.mode == .flood ? Self.floodStatusDuration : Self.zeroHopStatusDuration
        guard date.timeIntervalSince(advert.sentAt) < shownFor else { return nil }
        guard advert.mode == .flood else {
            return (advert.mode, advert.sentAt, "not repeated by design: use Discover to see who hears you")
        }
        if advert.copies.isEmpty {
            return (advert.mode, advert.sentAt,
                    date.timeIntervalSince(advert.sentAt) >= Echo.wait ? "no repeat heard here" : "listening for repeats…")
        }
        let names = Array(Set(advert.copies.map { relayLabel($0.firstHop) })).sorted()
        let count = advert.copies.count, farthest = advert.copies.map(\.hops).max() ?? 0
        return (advert.mode, advert.sentAt,
                "repeated by \(names.joined(separator: ", "))  \(count) cop\(count == 1 ? "y" : "ies") heard, farthest \(farthest) hop\(farthest == 1 ? "" : "s")")
    }

    // MARK: Work

    /// Background readings (airtime, Spot Finder): a missed one is logged, not shown; the next one follows soon.
    private func runReading(_ what: StaticString, _ work: @escaping @MainActor (MeshStore) async throws -> Void) {
        tracker?.begin()
        Task { [weak self, tracker] in
            defer { tracker?.end() }
            guard let self else { return }
            do {
                try await work(self)
            } catch let error as ClientError {
                Diagnostics.app.error("\(what, privacy: .public) reading missed: \(error.description, privacy: .public)")
            } catch {
                Diagnostics.app.error("\(what, privacy: .public) reading missed")
            }
        }
    }

    /// Runs async work tracked by the WorkTracker; errors are kept in `lastError`.
    private func run(_ work: @escaping @MainActor (MeshStore) async throws -> Void) {
        tracker?.begin()
        Task { [weak self, tracker] in
            defer { tracker?.end() }
            guard let self else { return }
            do {
                try await work(self)
            } catch {
                self.lastError = "\(error)"
            }
        }
    }

    /// How long to wait before trying a failed reconnection again.
    public static let reconnectRetryInterval: TimeInterval = 10
    /// When to try the failed reconnection again (nil = no retry pending).
    private var reconnectRetryAt: Date?

    private func retryReconnection() {
        guard let at = reconnectRetryAt, now() >= at, case .reconnecting(let name) = connection, lastDevice == name
        else { return }
        reconnectRetryAt = nil
        Diagnostics.app.notice("trying the reconnection again")
        connection = .connecting(name)
        run { store in try await store.connectNow(name, reconnecting: true) }
    }

    /// How the last connection loaded the contacts.
    public enum ContactsSync: String, Sendable {
        case all = "all contacts"
        case changes = "changes since the last sync"
        case allAfterMismatch = "all contacts: the radio's count did not match"
    }
    public private(set) var contactsSync: ContactsSync = .all

    private func connectNow(_ name: String, reconnecting: Bool = false) async throws {
        do {
            // Reconnecting to the same radio: ask only for the contacts changed since the last sync. lastmod has
            // 1-second resolution and the filter is "newer than": ask from one second earlier (MyMesh.cpp:2576).
            let previousKey = device?.publicKey
            let changedSince = reconnecting && contactsLastModified > 0 && !contacts.isEmpty
                ? previousKey.map { (key: Data($0), since: contactsLastModified - 1) } : nil
            let radio = try await client.connect(name: name, changedSince: changedSince)
            device = DeviceInfo(
                name: name, nodeName: radio.selfInfo.name, publicKey: Array(radio.selfInfo.publicKey),
                radio: RadioParameters(radio.selfInfo),
                // (0, 0) means "no position set".
                latitude: radio.selfInfo.latitude == 0 && radio.selfInfo.longitude == 0 ? nil : Double(radio.selfInfo.latitude) / 1e6,
                longitude: radio.selfInfo.latitude == 0 && radio.selfInfo.longitude == 0 ? nil : Double(radio.selfInfo.longitude) / 1e6)
            device?.model = radio.deviceInfo.model
            device?.txPower = Int(radio.selfInfo.txPower)
            device?.maxTxPower = Int(radio.selfInfo.maxTxPower)
            device?.shareLocation = radio.selfInfo.advertLocationPolicy != 0
            device?.manualAddContacts = radio.selfInfo.manualAddContacts & 1 == 1
            device?.pathHashSize = radio.deviceInfo.pathHashMode.map { Int($0) + 1 }
            device?.maxContacts = Int(radio.deviceInfo.maxContactsHalf) * 2
            device?.capabilities = Capabilities(protocolVersion: Int(radio.deviceInfo.firmwareVersion))
            applySelfInfo(radio.selfInfo)
            if radio.contactsAreChanges {
                radio.contacts.forEach(upsert)
                contactsLastModified = max(contactsLastModified, radio.contactsLastModified)
                contactsSync = .changes
                if let total = radio.contactsTotal, contacts.count != Int(total) {
                    // Something was removed meanwhile: only a full list says what.
                    let all = try await client.contactsSync(since: nil)
                    contacts = all.contacts.map(Contact.init)
                    contactsLastModified = all.lastModified
                    contactsSync = .allAfterMismatch
                }
                Diagnostics.app.notice("contacts: \(self.contactsSync.rawValue, privacy: .public), \(radio.contacts.count, privacy: .public) changed")
            } else {
                contacts = radio.contacts.map(Contact.init)
                contactsLastModified = radio.contactsLastModified
                contactsSync = .all
            }
            radioClockOffset = TimeInterval(radio.radioTime) - now().timeIntervalSince1970
            try await loadChannels(count: radio.deviceInfo.maxChannels)
            // A link lost between setting a channel's region and clearing it leaves the override in the radio's
            // memory, where it would steer every flood send: clear it whenever a channel has a region.
            if !channelRegions.isEmpty, capabilities.supports(.defaultRegion) { try await client.setFloodScope(key: nil) }
            connectedAt = now()
            lastError = nil  // a successful (re)connection clears earlier errors (e.g. commands lost when the link dropped)
            heardLog.removeAll()
            nearestHops.removeAll()
            relayHops.removeAll()
            discovery = nil
            heardPackets.removeAll()
            airtimeSamples.removeAll()
            if capabilities.supports(.discoveryAndStats), let stats = try? await client.radioStats() {
                airtimeSamples.append((now(), stats.txAirSeconds, stats.rxAirSeconds, stats.noiseFloor))
            }
            packetTimes.removeAll()
            lastPacket = nil
            connection = .connected(name)
            // Spec startup: drain messages queued while no app was connected.
            for message in try await client.syncMessages() { receive(message) }
        } catch {
            if case ClientError.firmwareTooOld = error {
                // Do not keep retrying a radio MeshMac cannot talk to.
                lastDevice = nil
                client.stopScan()
                connection = .disconnected
            }
            if lastDevice == name, case .connecting = connection {
                if reconnecting {
                    // Keep trying until it works or the user disconnects.
                    connection = .reconnecting(name)
                    reconnectRetryAt = now().addingTimeInterval(Self.reconnectRetryInterval)
                } else {
                    connection = .disconnected
                }
            }
            throw error
        }
    }

    /// Reads every slot (GET_CHANNEL, local to the radio). Empty slots have an empty name
    /// (BaseChatMesh.cpp:926-931).
    private func loadChannels(count: UInt8) async throws {
        channelSlotCount = count
        var slots: [ChannelSlot] = []
        channelSecrets.removeAll()
        for index in 0..<count {
            let (name, secret) = try await client.getChannel(index)
            guard !name.isEmpty else { continue }
            slots.append(ChannelSlot(index: index, name: name))
            channelSecrets[index] = secret
        }
        channels = slots
        matchChatsToChannels(slots: 0..<count)
    }

    /// A slot's chat belongs to the channel it was written in: when the slot is freed or holds another
    /// channel (removed here, or replaced from another app), its messages, unread count, draft and
    /// "keep history" mark are dropped, on screen and on disk.
    private func matchChatsToChannels(slots: some Sequence<UInt8>) {
        var changed = false
        for slot in slots {
            let current = channels.first { $0.index == slot }?.name
            if let previous = chatChannelNames[slot], previous != current {
                let chat = ChatID.channel(slot)
                chats[chat] = nil
                unread[chat] = nil
                drafts[chat] = nil
                keptChannels.remove(slot)
                channelRegions[slot] = nil
                changed = true
            }
            if chatChannelNames[slot] != current {
                chatChannelNames[slot] = current
                changed = true
            }
        }
        if changed { saveHistory() }
    }

    private func append(_ message: ChatMessage, to chat: ChatID) {
        var message = message
        if case .incoming = message.direction {
            message.receivedAt = now()
        } else if message.sentAt == nil {
            message.sentAt = now()
        }
        chats[chat, default: []].append(message)
        defer { saveHistory() }
        if case .incoming = message.direction, chat != openChat { unread[chat, default: 0] += 1 }
    }

    // MARK: Events from the radio

    private func handle(_ event: ClientEvent) {
        switch event {
        case .disconnected(let reason):
            if let name = lastDevice {
                // Say why we are reconnecting; cleared once connected again.
                lastError = "connection lost: \(reason ?? "no reason given")"
                connection = .reconnecting(name)
                client.startScan()
                // Do not depend on the scan alone: a radio still bonded to this Mac may never show up in one.
                reconnectRetryAt = now().addingTimeInterval(Self.reconnectRetryInterval)
            } else {
                connection = .disconnected
            }
        case .deviceDiscovered(let name):
            if !devices.contains(name) { devices.append(name) }
            if case .reconnecting(let target) = connection, target == name {
                client.stopScan()
                connection = .connecting(name)
                run { store in try await store.connectNow(name, reconnecting: true) }
            }
        case .bluetoothState:
            break
        case .push(let push):
            handle(push)
        case .frame(let direction, let bytes):
            log(direction, bytes)
        }
    }

    private func log(_ direction: FrameDirection, _ bytes: Data) {
        let name: String
        let meaning: String
        do {
            switch direction {
            case .appToRadio:
                let command = try FrameCodec.decodeCommand(bytes)
                (name, meaning) = (command.name, FrameMeaning.describe(command))
            case .radioToApp:
                let frame = try FrameCodec.decodeRadioFrame(bytes)
                (name, meaning) = (frame.name, FrameMeaning.describe(frame))
            }
        } catch {
            name = bytes.first.map { String(format: "code 0x%02x", $0) } ?? "empty"
            meaning = "not decoded: \(error)"
        }
        frameLog.append(FrameLogEntry(
            id: nextFrameLogID, date: now(), direction: direction, bytes: bytes, name: name, meaning: meaning))
        nextFrameLogID += 1
        if frameLog.count > Self.frameLogLimit { frameLog.removeFirst(frameLog.count - Self.frameLogLimit) }
    }

    private func handle(_ push: Push) {
        switch push {
        case .newAdvert(let frame):
            upsert(frame)
        case .advert(let key):
            // The radio refreshed the contact's lastmod (BaseChatMesh.cpp:198); same clock, no round trip.
            if let index = contacts.firstIndex(where: { $0.publicKey == key }) { contacts[index].lastHeard = radioNow }
        case .traceData(let trace):
            traceArrived(trace)
        case .controlData(let snr, _, _, let payload):
            discoveryAnswer(payload, snr: snr)
        case .rxLog(let snr, _, let raw):
            countPacket(snr: snr)
            heard(raw, snr: snr)
            matchEcho(raw)
            matchAdvertEcho(raw)
            rememberGroupText(raw, snr: snr)
            logEnvironment(raw, snr: snr)
            rememberPacket(raw, snr: snr)
            overheardTrace(raw)
        case .pathUpdated:
            run { store in
                // lastmod has 1-second resolution and the filter is "newer than": ask from one second earlier
                // so a change in the same second as the last one is not missed (MyMesh.cpp:2397).
                let since = store.contactsLastModified > 0 ? store.contactsLastModified - 1 : 0
                let (changed, lastmod) = try await store.client.getContacts(since: since)
                changed.forEach(store.upsert)
                store.contactsLastModified = max(store.contactsLastModified, lastmod)
            }
        case .messageWaiting:
            run { store in
                for message in try await store.client.syncMessages() { store.receive(message) }
            }
        case .sendConfirmed(let ack, _):
            for (chat, messages) in chats {
                if let index = messages.firstIndex(where: { $0.expectedAck == ack }) {
                    chats[chat]?[index].direction = .outgoing(.delivered)
                }
            }
            saveHistory()
        }
    }

    // MARK: Echoes

    /// A copy of one of my public messages: same encrypted payload. The radio logs it, then drops it as
    /// already sent (Mesh.cpp:651).
    private func matchEcho(_ raw: Data) {
        guard let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == 0x05, packet.pathLength.hops > 0
        else { return }
        for (chat, var messages) in chats {
            guard case .channel = chat,
                  let index = messages.lastIndex(where: { $0.echo?.payload == packet.payload })
            else { continue }
            let firstHop = packet.path.prefix(packet.pathLength.hashSize)
            if !messages[index].echo!.firstHops.contains(firstHop) {
                messages[index].echo!.firstHops.append(firstHop)
                chats[chat] = messages
            }
            return
        }
    }

    /// Who passed on one of my public messages, as of `date`; nil if it is not one of my public messages.
    public func repeatStatus(of message: ChatMessage, at date: Date) -> RepeatStatus? {
        guard let echo = message.echo else { return nil }
        if echo.firstHops.isEmpty {
            return date.timeIntervalSince(echo.sentAt) >= Echo.wait ? .noneHeard : .waiting
        }
        return .repeatedBy(Array(Set(echo.firstHops.map(relayLabel))).sorted())
    }

    /// The repeater a path ID stands for: a name, `A or B?` when several share it, or `an unknown repeater`.
    /// Only repeaters and room servers pass packets on; path entries are key prefixes (Mesh.cpp:349).
    private func relayLabel(_ hop: Data) -> String {
        let names = contacts.filter { ($0.type == .repeater || $0.type == .room) && $0.publicKey.prefix(hop.count) == hop }
            .map(\.name).sorted()
        switch names.count {
        case 0: return "an unknown repeater"
        case 1: return names[0]
        default: return names.joined(separator: " or ") + "?"
        }
    }

    // MARK: History

    // MARK: Channel regions

    public static let channelRegionNeedsFirmware = "a channel region needs companion firmware 1.15 or later"

    /// Sets a channel's own region (nil = none: the radio's default region). Nothing is sent to the radio now.
    public func setChannelRegion(_ name: String, region: String?) {
        guard let slot = channels.first(where: { $0.name == name })?.index else { return }
        if region != nil, !capabilities.supports(.defaultRegion) {
            lastError = Self.channelRegionNeedsFirmware
            return
        }
        let normalized = region.map(RegionScope.normalize)
        channelRegions[slot] = normalized?.isEmpty == false ? normalized : nil
        saveHistory()
    }

    /// Sends in a channel. With a region of its own, the radio gets that region as a temporary override just for
    /// this message (MyMesh.cpp:1978-1985), cleared right after; the radio's default region is never changed.
    private func sendInChannel(_ index: UInt8, text: String, timestamp: UInt32) async throws {
        guard let region = channelRegions[index], capabilities.supports(.defaultRegion) else {
            try await client.sendChannelText(channel: index, text: text, timestamp: timestamp)
            return
        }
        try await client.setFloodScope(key: RegionScope.key(region))
        do {
            try await client.sendChannelText(channel: index, text: text, timestamp: timestamp)
        } catch {
            // If the link is gone this fails too: the next connection clears the override.
            try? await client.setFloodScope(key: nil)
            throw error
        }
        try await client.setFloodScope(key: nil)
    }

    /// Marks a channel "keep history": all its messages are kept on disk, not only mine.
    public func setKeepHistory(_ chat: ChatID, _ keep: Bool) {
        guard case .channel(let slot) = chat else { return }
        if keep { keptChannels.insert(slot) } else { keptChannels.remove(slot) }
        saveHistory()
    }

    /// Empties every chat, on screen and on disk.
    public func deleteAllHistory() {
        chats.removeAll()
        unread.removeAll()
        saveHistory()
    }

    /// Empties a chat, on screen and on disk.
    public func deleteHistory(_ chat: ChatID) {
        chats[chat] = nil
        unread[chat] = nil
        saveHistory()
    }

    /// Kept on disk: direct messages, my channel messages, and all messages of kept channels.
    private func isKept(_ message: ChatMessage, in chat: ChatID) -> Bool {
        switch chat {
        case .contact: true
        case .channel(let slot):
            if keptChannels.contains(slot) { true } else if case .outgoing = message.direction { true } else { false }
        }
    }

    private func isExpired(_ date: Date?) -> Bool {
        guard let date else { return false }
        return now().timeIntervalSince(date) > Self.historyRetention
    }

    private func saveHistory() {
        guard let history else { return }
        var stored: [HistorySnapshot.Message] = []
        for (chat, messages) in chats {
            let key: String
            switch chat {
            case .contact(let name): key = "contact:" + name
            case .channel(let slot): key = "channel:\(slot)"
            }
            for m in messages where isKept(m, in: chat) && !isExpired(m.receivedAt ?? m.sentAt) {
                var sender: String?
                var status: String?
                switch m.direction {
                case .incoming(let name): sender = name
                case .outgoing(.sent): status = "sent"
                case .outgoing(.sending): status = "not confirmed: the app closed while sending"
                case .outgoing(.unconfirmed(let reason)): status = "not confirmed: " + reason
                case .outgoing(.delivered): status = "delivered"
                case .outgoing(.notSent(let reason)): status = "not sent: " + reason
                }
                stored.append(.init(
                    chat: key, sender: sender, text: m.text, status: status, sentAt: m.sentAt, receivedAt: m.receivedAt,
                    reactions: m.reactions.isEmpty ? nil : m.reactions.map { .init(emoji: $0.emoji, sender: $0.sender) }))
            }
        }
        stored.sort { ($0.receivedAt ?? $0.sentAt ?? .distantPast) < ($1.receivedAt ?? $1.sentAt ?? .distantPast) }
        history.save(HistorySnapshot(
            messages: stored, keptChannels: keptChannels.sorted(),
            channelNames: Dictionary(uniqueKeysWithValues: chatChannelNames.map { (String($0.key), $0.value) }),
            channelRegions: Dictionary(uniqueKeysWithValues: channelRegions.map { (String($0.key), $0.value) })))
    }

    private func loadHistory() {
        guard let snapshot = history?.load() else { return }
        keptChannels = Set(snapshot.keptChannels)
        for (slot, region) in snapshot.channelRegions ?? [:] {
            if let slot = UInt8(slot) { channelRegions[slot] = region }
        }
        for (slot, name) in snapshot.channelNames ?? [:] {
            if let slot = UInt8(slot) { chatChannelNames[slot] = name }
        }
        for m in snapshot.messages where !isExpired(m.receivedAt ?? m.sentAt) {
            let chat: ChatID
            if m.chat.hasPrefix("contact:") {
                chat = .contact(String(m.chat.dropFirst(8)))
            } else if let slot = UInt8(m.chat.dropFirst(8)) {
                chat = .channel(slot)
            } else { continue }
            let direction: ChatMessage.Direction
            if let sender = m.sender {
                direction = .incoming(sender: sender)
            } else if m.status == "delivered" {
                direction = .outgoing(.delivered)
            } else if let status = m.status, status.hasPrefix("not sent: ") {
                direction = .outgoing(.notSent(reason: String(status.dropFirst(10))))
            } else if let status = m.status, status.hasPrefix("not confirmed: ") {
                direction = .outgoing(.unconfirmed(reason: String(status.dropFirst(15))))
            } else {
                direction = .outgoing(.sent)
            }
            var message = ChatMessage(direction: direction, text: m.text)
            message.sentAt = m.sentAt
            message.receivedAt = m.receivedAt
            message.reactions = (m.reactions ?? []).map { Reaction(emoji: $0.emoji, sender: $0.sender) }
            if m.sender != nil { message.pendingReaction = Reactions.parse(m.text, inChannel: chat.isChannel) }
            chats[chat, default: []].append(message)
        }
        saveHistory()  // drops what expired
    }

    // MARK: Packets

    /// Raw packets heard since connecting (newest last, capped). Decoded on demand, so names resolve with the
    /// contacts known at display time. Memory only.
    private var heardPackets: [(id: Int, date: Date, snr: Double, raw: Data)] = []
    @ObservationIgnored private var nextPacketID = 0
    static let heardPacketsLimit = 1000

    private func rememberPacket(_ raw: Data, snr: Double) {
        heardPackets.append((nextPacketID, now(), snr, raw))
        nextPacketID += 1
        if heardPackets.count > Self.heardPacketsLimit { heardPackets.removeFirst(heardPackets.count - Self.heardPacketsLimit) }
    }

    /// Every packet heard since connecting, decoded (layouts: Packet.h:8-32, Mesh.cpp).
    public func packets() -> [PacketSummary] {
        var seen: [Data: Int] = [:]
        return heardPackets.map { entry in
            guard let packet = try? FrameCodec.decodePacket(entry.raw) else {
                return PacketSummary(id: entry.id, date: entry.date, snr: entry.snr, kind: "undecodable", route: "", details: "\(entry.raw.count) bytes")
            }
            // A copy: same type and payload (how the radio detects duplicates, Mesh.cpp:141).
            let identity = Data([packet.payloadType]) + packet.payload
            seen[identity, default: 0] += 1
            let copies = seen[identity]!
            return PacketSummary(
                id: entry.id, date: entry.date, snr: entry.snr, kind: Self.kindName(packet), route: routeName(packet),
                path: pathText(packet), details: details(packet), copy: copies > 1 ? copies : nil)
        }
    }

    private static func kindName(_ p: MeshPacket) -> String {
        switch p.payloadType {
        case 0x00: "request"
        case 0x01: "response"
        case 0x02: "direct message"
        case 0x03: "ack"
        case 0x04: "advert"
        case 0x05: "channel message"
        case 0x06: "channel data"
        case 0x07: "anonymous request"
        case 0x08: "path"
        case 0x09: "trace"
        case 0x0A: "multipart"
        case 0x0B:
            switch p.payload.first.map({ $0 & 0xF0 }) {
            case 0x80: "discovery request"
            case 0x90: "discovery answer"
            default: "control"
            }
        case 0x0F: "custom"
        default: "type \(p.payloadType)"
        }
    }

    private func routeName(_ p: MeshPacket) -> String {
        switch p.routeType {
        case .flood: "flood"
        case .transportFlood: "scoped flood"
        case .direct: p.pathLength.hops == 0 ? "zero-hop" : "direct"
        case .transportDirect: "scoped direct"
        }
    }

    private func pathText(_ p: MeshPacket) -> String? {
        let hops = p.pathLength.isUnknown ? 0 : p.pathLength.hops
        guard hops > 0 else { return nil }
        // Direct-routed: the path is where it is going (Mesh.cpp:335-340).
        if p.routeType == .direct || p.routeType == .transportDirect { return "\(hops) hop\(hops == 1 ? "" : "s") left" }
        let size = p.pathLength.hashSize
        let ids = stride(from: 0, to: hops * size, by: size).map { p.path.dropFirst($0).prefix(size) }
        return "via " + ids.map(pathLabel).joined(separator: " › ")
    }

    /// A path ID as a name: `?<hex>` unknown, `A/B?` ambiguous. Only repeaters and room servers pass packets on.
    private func pathLabel(_ id: Data) -> String {
        let names = contacts.filter { ($0.type == .repeater || $0.type == .room) && $0.publicKey.prefix(id.count) == id }
            .map(\.name).sorted()
        switch names.count {
        case 0: return "?" + id.map { String(format: "%02x", $0) }.joined()
        case 1: return names[0]
        default: return names.joined(separator: "/") + "?"
        }
    }

    private func details(_ p: MeshPacket) -> String? {
        let myID = device?.publicKey.first
        switch p.payloadType {
        case MeshPacket.payloadTypeAdvert:
            guard let advert = try? FrameCodec.decodeAdvert(p.payload) else { return nil }
            if let myKey = device?.publicKey, Array(advert.publicKey) == myKey { return "my advert" }
            let name = contacts.first { $0.publicKey == advert.publicKey }?.name
                ?? advert.publicKey.prefix(4).map { String(format: "%02x", $0) }.joined()
            return "from \(name)"
        case 0x05, 0x06:
            guard let hash = p.payload.first else { return nil }
            guard let slot = channelSecrets.first(where: { ChannelCrypto.channelHash($0.value) == hash })?.key,
                  let channel = channels.first(where: { $0.index == slot })
            else { return "channel I don't have (ID \(String(format: "%02x", hash)))" }
            let mine = chats[.channel(slot)]?.contains { $0.echo?.payload == p.payload } == true
            return channel.name + (mine ? "  copy of my message" : "")
        case 0x00, 0x01, 0x02, 0x08:
            // dest hash, src hash in clear (Mesh.cpp:133-136).
            guard let dest = p.payload.first else { return nil }
            return dest == myID ? "to me" : "between others"
        case 0x07:
            guard let dest = p.payload.first else { return nil }
            return dest == myID ? "to me" : "to \(pathLabel(Data([dest])))"
        default:
            return nil
        }
    }

    // MARK: Node details

    /// `(field, value)` pairs for a contact; values use two spaces between parts. Unknown fields are left out.
    public func nodeDetails(_ contact: Contact, at date: Date) -> [(field: String, value: String)] {
        var lines: [(String, String)] = [("type", contact.type.rawValue)]
        lines.append(("key", contact.publicKey.map { String(format: "%02x", $0) }.joined()))
        if let id = contact.publicKey.first {
            let others = contacts.filter { $0.publicKey != contact.publicKey && $0.publicKey.first == id }.map(\.name).sorted()
            lines.append(("ID", String(format: "%02x", id) + (others.isEmpty ? "" : "  shared with " + others.joined(separator: ", "))))
        }
        switch contact.routeHops {
        case nil: lines.append(("route", "unknown"))
        case 0: lines.append(("route", "direct"))
        case let hops?:
            let size = contact.routeHashSize
            let ids = stride(from: 0, to: min(hops * size, contact.routePath.count), by: size)
                .map { contact.routePath.dropFirst($0).prefix(size) }
            lines.append(("route", "\(hops) hop\(hops == 1 ? "" : "s"): " + ids.map(pathLabel).joined(separator: " › ")))
        }
        if let age = lastHeardAge(of: contact, at: date) { lines.append(("last heard", Age.text(seconds: age))) }
        if let hops = contact.lastAdvertHops {
            lines.append(("last advert", "\(hops) hop\(hops == 1 ? "" : "s")" + (contact.lastAdvertSNR.map { String(format: "  SNR %.1f", $0) } ?? "")))
        }
        if let lat = contact.latitude, let lon = contact.longitude {
            var value = String(format: "%.6f, %.6f", lat, lon)
            if let myLat = device?.latitude, let myLon = device?.longitude {
                value += "  \(Int(Self.kilometres(myLat, myLon, lat, lon).rounded())) km away"
            }
            lines.append(("position", value))
        }
        if let heard = directRepeaters(at: date).first(where: { $0.label == contact.name }) {
            lines.append(("heard directly", "\(heard.packets) packet\(heard.packets == 1 ? "" : "s")  SNR \(String(format: "%.1f", heard.averageSNR))"))
        }
        let repeated = chats.values.joined().filter { $0.echo?.firstHops.contains { relayLabel($0) == contact.name } == true }.count
        if repeated > 0 { lines.append(("repeated my messages", "\(repeated)")) }
        if let answer = discovery?.answers.first(where: { contact.publicKey.prefix($0.key.count) == $0.key })?.value {
            lines.append(("discovery", String(format: "they hear me %.1f  I hear them %.1f", answer.heardMe, answer.snr)))
        }
        return lines
    }

    // MARK: Radio settings (read-only)

    /// Why the last setting change was not applied, if it was not.
    public private(set) var settingsMessage: String?

    // MARK: Adding and removing channels (the UI confirms first; nothing is transmitted)

    /// Channel slots on the radio (DEVICE_INFO).
    public private(set) var channelSlotCount: UInt8 = 0

    /// Joins a channel: `#name` derives its key from the name; any other name needs the key someone shared
    /// (32 hex characters).
    public func addChannel(_ name: String, key: String? = nil) {
        var name = name.trimmingCharacters(in: .whitespaces)
        // Other apps lowercase hashtag names: "#Ciclismo" must land in the same channel as "#ciclismo".
        if name.hasPrefix("#") { name = name.lowercased() }
        if let key {
            guard let secret = Self.channelKey(key) else {
                settingsMessage = "a channel key is 32 hexadecimal characters"
                return
            }
            writeChannel(name, secret: secret)
        } else if name.hasPrefix("#"), name.count > 1 {
            writeChannel(name, secret: ChannelCrypto.hashtagSecret(name))
        } else {
            settingsMessage = "a private channel needs its key; names starting with # need none"
        }
    }

    // MARK: Links

    /// What the last opened `meshcore://` link would add; nil when none is open.
    public private(set) var linkOffer: LinkOffer?

    /// Opens a `meshcore://` link (clicked in a message or opened from another app): only shows what it would add.
    public func openLink(_ text: String) {
        let link: MeshLink
        do {
            guard let parsed = try MeshLink.parse(text) else { return }
            link = parsed
        } catch {
            linkOffer = LinkOffer(problem: "\(error)")
            return
        }
        switch link {
        case .contact(let name, let key, let type):
            linkOffer = LinkOffer(action: .addContact(name: name, publicKey: key, type: type))
        case .channel(var name, let given, let region):
            // Other apps lowercase hashtag names; the key from the name when the link has none.
            if name.hasPrefix("#") { name = name.lowercased() }
            let usual = name.hasPrefix("#") ? ChannelCrypto.hashtagSecret(name) : nil
            guard let secret = given ?? usual else { return }
            if let slot = channelSecrets.first(where: { $0.value == secret })?.key {
                let current = channels.first { $0.index == slot }?.name ?? name
                linkOffer = LinkOffer(problem: "you already have this channel: \(current) in slot \(slot)")
                return
            }
            var offer = LinkOffer(action: .joinChannel(name: name, secret: secret))
            if let usual, secret != usual {
                offer.warnings.append("this is not the usual key of \(name): it is a different channel with the same name")
            }
            linkOffer = offer
            guard let region else { return }
            // The channel's region is a suggestion kept by the phone app; MeshMac never changes the radio's region
            // for it, it only says when the two differ (the radio's default region decides how my messages travel).
            let wanted = RegionScope.normalize(region)
            run { store in
                let radio = store.capabilities.supports(.defaultRegion)
                    ? try await store.client.readDefaultRegion().map(RegionScope.normalize).flatMap { $0.isEmpty ? nil : $0 } : nil
                guard radio != wanted, store.linkOffer == offer else { return }
                let mine = radio.map { "your radio's default region is #\($0)" } ?? "your radio has no default region"
                store.linkOffer?.warnings.append(
                    "this channel's region is #\(wanted), \(mine): messages you send here may not reach everyone in the channel")
            }
        }
    }

    /// Adds what the open link offers (the user accepted it).
    public func acceptLink() {
        guard let action = linkOffer?.action else { return }
        linkOffer = nil
        switch action {
        case .joinChannel(let name, let secret):
            writeChannel(name, secret: secret)
        case .addContact(let name, let key, let type):
            let advertType: AdvertType = switch type {
            case .repeater: .repeater
            case .room: .room
            case .sensor: .sensor
            default: .chat
            }
            run { store in
                try await store.client.addContact(publicKey: key, type: advertType, name: name)
                // The radio now has it with no route; shown at once, without reading every contact again.
                store.contacts.removeAll { $0.publicKey == key }
                store.contacts.append(Contact(publicKey: key, name: name, type: type, routeHops: nil))
            }
        }
    }

    /// Closes the open link without adding anything.
    public func dismissLink() { linkOffer = nil }

    /// The `meshcore://` link that shares a channel.
    public func channelLink(_ name: String) -> String? {
        guard let slot = channels.first(where: { $0.name == name })?.index, let secret = channelSecrets[slot] else { return nil }
        return MeshLink.channelLink(name: name, secret: secret)
    }

    /// Creates a private channel with a new random key (shown afterwards so it can be shared).
    public func createChannel(_ name: String) {
        var generator = SystemRandomNumberGenerator()
        writeChannel(name.trimmingCharacters(in: .whitespaces),
                     secret: Data((0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }))
    }

    /// Frees a channel's slot (empty name, zero key). Public (slot 0) stays.
    public func removeChannel(_ name: String) {
        guard let slot = channels.first(where: { $0.name == name })?.index, slot != 0 else { return }
        settingsMessage = nil
        run { store in
            try await store.client.setChannel(slot, name: "", secret: Data(repeating: 0, count: 16))
            try await store.readChannel(slot)
        }
    }

    /// The key a channel uses, as 32 hex characters, to share it. Shown only on request; never stored.
    public func channelKeyText(_ slot: UInt8) -> String? {
        channelSecrets[slot].map { $0.map { String(format: "%02x", $0) }.joined() }
    }

    /// Longest channel name the radio keeps (32-byte field, NUL included).
    public static let maxChannelNameBytes = 31

    private func writeChannel(_ name: String, secret: Data) {
        if let existing = channels.first(where: { $0.name == name }) {
            settingsMessage = "channel \(name) is already in slot \(existing.index)"
            return
        }
        guard !name.isEmpty, name.utf8.count <= Self.maxChannelNameBytes else {
            settingsMessage = "a channel name is 1 to \(Self.maxChannelNameBytes) bytes"
            return
        }
        guard let slot = (1..<max(channelSlotCount, 1)).first(where: { index in !channels.contains { $0.index == index } }) else {
            settingsMessage = "no free channel slot: remove a channel first"
            return
        }
        settingsMessage = nil
        run { store in
            try await store.client.setChannel(slot, name: name, secret: secret)
            try await store.readChannel(slot)
        }
    }

    /// Reads one slot back after a change (an empty name = free).
    private func readChannel(_ slot: UInt8) async throws {
        let (name, secret) = try await client.getChannel(slot)
        channels.removeAll { $0.index == slot }
        channelSecrets[slot] = nil
        if !name.isEmpty {
            channels.append(ChannelSlot(index: slot, name: name))
            channels.sort { $0.index < $1.index }
            channelSecrets[slot] = secret
        }
        matchChatsToChannels(slots: [slot])
    }

    static func channelKey(_ text: String) -> Data? {
        let hex = text.filter { !$0.isWhitespace }
        guard hex.count == 32, hex.allSatisfy(\.isHexDigit) else { return nil }
        return Data(stride(from: 0, to: 32, by: 2).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        })
    }

    private func applySelfInfo(_ info: SelfInfo) {
        device?.txPower = Int(Int8(bitPattern: info.txPower))
        device?.maxTxPower = Int(info.maxTxPower)
        device?.shareLocation = info.advertLocationPolicy != 0
        device?.manualAddContacts = info.manualAddContacts & 1 == 1
        device?.telemetryModes = info.telemetryModes
        device?.multiAcks = info.multiAcks
    }

    public enum Change: Sendable, Equatable {
        case airtimeLimit(percent: Int)
        case locationSharing(Bool)
        case transmitPower(dBm: Int)
        case autoAddAll
        /// Types: companions, repeaters, rooms, sensors; nil hops = no limit.
        case autoAdd(types: [String], upToHops: Int?)
        case pathHashSize(bytes: Int)
        /// nil = none.
        case defaultRegion(String?)
    }

    /// Applies one confirmed change and reads it back. Changes the radio: only call on the user's Apply + confirm.
    public func apply(_ change: Change) {
        apply([change])
    }

    /// Applies confirmed changes one after another, each from the values read back after the previous one
    /// (SET_OTHER_PARAMS carries several options at once, so they must not be prepared from stale values).
    public func apply(_ changes: [Change]) {
        settingsMessage = nil
        guard connection.isConnected, let d = device else { return }
        for change in changes {
            if let feature = feature(of: change), !capabilities.supports(feature) {
                settingsMessage = "\(feature.label) needs firmware \(feature.requirement.release) or later"
                return
            }
            if case .transmitPower(let dBm) = change, let max = d.maxTxPower, dBm < -9 || dBm > max {
                settingsMessage = "transmit power must be between -9 and \(max) dBm"
                return
            }
        }
        run { store in
            do {
                for change in changes { try await store.applyNow(change) }
            } catch {
                store.settingsMessage = "the radio did not accept the change: \(error)"
            }
        }
    }

    private func applyNow(_ change: Change) async throws {
        guard let d = device else { return }
        let manual: UInt8 = d.manualAddContacts == true ? 1 : 0
        let location: UInt8 = d.shareLocation == true ? 1 : 0
        let store = self
        switch change {
        case .airtimeLimit(let percent):
            // limit = 1 / (1 + factor) (Dispatcher.cpp:42)
            let factor = 100.0 / Double(percent) - 1
            try await store.client.applySetting(.setTuningParams(rxDelay: store.settingsReport?.rxDelay ?? 0, airtimeFactor: factor))
            guard store.capabilities.supports(.airtimeLimit) else { break }  // cannot be read back before 1.7.3
            let tuning = try await store.client.readTuning()
            store.settingsReport?.rxDelay = tuning.rxDelay
            store.settingsReport?.airtimeFactor = tuning.airtimeFactor
        case .locationSharing(let on):
            try await store.client.applySetting(.setOtherParams(
                manualAdd: manual, telemetry: d.telemetryModes, advertLocationPolicy: on ? 1 : 0, multiAcks: d.multiAcks))
            store.applySelfInfo(try await store.client.readSelfInfo())
        case .transmitPower(let dBm):
            try await store.client.applySetting(.setTxPower(dBm: Int8(dBm)))
            store.applySelfInfo(try await store.client.readSelfInfo())
        case .autoAddAll:
            try await store.client.applySetting(.setOtherParams(
                manualAdd: 0, telemetry: d.telemetryModes, advertLocationPolicy: location, multiAcks: d.multiAcks))
            store.applySelfInfo(try await store.client.readSelfInfo())
        case .autoAdd(let types, let hops):
            // Bits: 1 companions, 2 repeaters, 3 rooms, 4 sensors (MyMesh.cpp:147-151); max hops N = up to N-1 hops.
            let bits: [String: UInt8] = ["companions": 1 << 1, "repeaters": 1 << 2, "rooms": 1 << 3, "sensors": 1 << 4]
            let config = types.compactMap { bits[$0] }.reduce(0, |)
            try await store.client.applySetting(.setOtherParams(
                manualAdd: 1, telemetry: d.telemetryModes, advertLocationPolicy: location, multiAcks: d.multiAcks))
            try await store.client.applySetting(.setAutoAddConfig(config: config, maxHops: hops.map { UInt8(min($0 + 1, 64)) } ?? 0))
            store.applySelfInfo(try await store.client.readSelfInfo())
            let autoAdd = try await store.client.readAutoAdd()
            store.settingsReport?.autoAddConfig = autoAdd.config
            store.settingsReport?.autoAddMaxHops = autoAdd.maxHops
        case .defaultRegion(let name):
            let region = name.map(RegionScope.normalize).flatMap { $0.isEmpty ? nil : $0 }
            try await store.client.applySetting(.setDefaultFloodScope(name: region, key: region.map(RegionScope.key)))
            store.settingsReport?.defaultScope = try await store.client.readDefaultRegion()
        case .pathHashSize(let bytes):
            try await store.client.applySetting(.setPathHashMode(UInt8(bytes - 1)))
            let info = try await store.client.readDeviceInfo()
            store.device?.pathHashSize = info.pathHashMode.map { Int($0) + 1 }
        }
    }

    /// What the connected radio's firmware supports.
    public var capabilities: Capabilities { device?.capabilities ?? Capabilities(protocolVersion: Capabilities.minimum) }

    /// The feature a change needs, for refusing it on older firmware.
    private func feature(of change: Change) -> Capabilities.Feature? {
        switch change {
        case .locationSharing, .autoAddAll: .locationAndAutoAddMode
        case .autoAdd: .discoveryAndStats
        case .pathHashSize: .pathHashSize
        case .defaultRegion: .defaultRegion
        case .airtimeLimit, .transmitPower: nil
        }
    }

    /// The last settings read from the radio. Memory only.
    public private(set) var settingsReport: RadioSettingsReport?

    /// Reads the settings not already known from the startup. Local queries, nothing changes on the radio.
    public func readRadioSettings() {
        run { store in store.settingsReport = try await store.client.readSettings(store.capabilities) }
    }

    /// `(setting, value, advice)`: advice is `ok`, `suggest …: why`, `note: …` or empty.
    public func radioSettingsLines() -> [(setting: String, value: String, advice: String)] {
        guard let d = device else { return [] }
        var lines: [(String, String, String)] = []
        let preset = RadioParameters.euUKNarrow
        if let r = d.radio {
            lines.append(("frequency", String(format: "%.3f MHz", Double(r.frequencyKHz) / 1000),
                          r.frequencyKHz == preset.frequencyKHz ? "ok" : "suggest 869.618 MHz: the EU/UK Narrow preset used by the mesh"))
            lines.append(("bandwidth", String(format: "%.1f kHz", Double(r.bandwidthHz) / 1000),
                          r.bandwidthHz == preset.bandwidthHz ? "ok" : "suggest 62.5 kHz: the EU/UK Narrow preset"))
            lines.append(("spreading factor", "\(r.spreadingFactor)", r.spreadingFactor == preset.spreadingFactor ? "ok" : "suggest 8: the EU/UK Narrow preset"))
            lines.append(("coding rate", "4/\(r.codingRate)", ""))
        }
        if let tx = d.txPower { lines.append(("transmit power", "\(tx) dBm", d.maxTxPower.map { "max \($0)" } ?? "")) }
        if let factor = settingsReport?.airtimeFactor {
            let limit = 100 / (1 + factor)
            let inBand = d.radio.map { r in
                Double(r.frequencyKHz) - Double(r.bandwidthHz) / 2000 >= 869_400 && Double(r.frequencyKHz) + Double(r.bandwidthHz) / 2000 <= 869_650
            } ?? false
            lines.append(("airtime limit", String(format: "%.0f%%", limit),
                          !inBand ? "" : limit <= 10.0001 ? "ok" : "suggest 10%: the EU duty-cycle limit for 869.4-869.65 MHz"))
        }
        if let size = d.pathHashSize {
            // MeshCore Italia: 2 bytes for most networks (www.meshcoreitalia.it/2026/06/12/path-hash/).
            let advice = size == 2 ? "ok" : size == 1
                ? "note: MeshCore Italia recommends 2 bytes for most networks (repeaters need firmware 1.14+)"
                : "note: meant for very large networks (at most 21 hops)"
            lines.append(("path hash size", "\(size) byte\(size == 1 ? "" : "s")", advice))
        }
        if let manual = d.manualAddContacts {
            var value = "all types"
            if manual, let config = settingsReport?.autoAddConfig, let hops = settingsReport?.autoAddMaxHops {
                let kinds = [(1, "companions"), (2, "repeaters"), (3, "rooms"), (4, "sensors")].filter { (config >> $0.0) & 1 == 1 }.map(\.1)
                value = kinds.isEmpty ? "none (manual)" : kinds.joined(separator: ", ") + (hops > 0 ? ", up to \(hops - 1) hops" : "")
            } else if manual {
                value = "manual"
            }
            lines.append(("auto-add contacts", value, ""))
        }
        if let max = d.maxContacts, max > 0 {
            let full = Double(contacts.count) >= Double(max) * 0.9
            lines.append(("contacts", "\(contacts.count) of \(max)", full ? "suggest auto-adding only nearby nodes: the list is full" : ""))
        }
        if let share = d.shareLocation {
            lines.append(("location sharing", share ? "on" : "off", share ? "note: your adverts include your position" : "ok"))
        }
        if let s = settingsReport, capabilities.supports(.defaultRegion) {
            var advice = ""
            if let best = suggestedRegion(), RegionScope.normalize(s.defaultScope ?? "") != best.name {
                advice = "suggest \(best.name): \(best.matched) of \(best.total) region-scoped packets heard use it"
            }
            lines.append(("default region", s.defaultScope.map(RegionScope.normalize) ?? "none", advice))
        }
        if let mv = settingsReport?.batteryMillivolts {
            lines.append(("battery", String(format: "%.2f V", Double(mv) / 1000), ""))
        }
        return lines
    }

    /// Region-scoped packets heard since connecting: payload type, payload, first transport code.
    private var scopedPacketsHeard: [(type: UInt8, payload: Data, code: UInt16)] {
        heardPackets.compactMap { entry in
            guard let p = try? FrameCodec.decodePacket(entry.raw), let code = p.transportCodes?.first else { return nil }
            return (p.payloadType, p.payload, code)
        }
    }

    /// How many region-scoped packets heard carry `name`'s code.
    public func regionCheck(_ name: String) -> (matched: Int, total: Int) {
        let key = RegionScope.key(name)
        let scoped = scopedPacketsHeard
        let matched = scoped.filter { RegionScope.code(key: key, payloadType: $0.type, payload: $0.payload) == $0.code }.count
        return (matched, scoped.count)
    }

    /// The community region (MeshCore Italia codes) that most region-scoped packets heard use, if any.
    public func suggestedRegion() -> (name: String, matched: Int, total: Int)? {
        RegionScope.italianRegions.map { name -> (String, Int, Int) in let r = regionCheck(name); return (name, r.matched, r.total) }
            .filter { $0.1 > 0 }
            .max { ($0.1, $1.0) < ($1.1, $0.0) }
            .map { (name: $0.0, matched: $0.1, total: $0.2) }
    }

    // MARK: Drafts and mentions

    /// The message box of each chat. Memory only.
    public private(set) var drafts: [ChatID: String] = [:]

    public func setDraft(_ text: String, for chat: ChatID) { drafts[chat] = text }

    /// Bytes left in a chat's message box (negative = too long to send).
    public func roomLeft(in chat: ChatID) -> Int {
        let text = (drafts[chat] ?? "").trimmingCharacters(in: .whitespaces)
        return MessageLimits.room(for: text, inChannel: chat.isChannel, nodeName: device?.nodeName ?? "")
    }

    /// Puts `@[name] ` at the start of the open chat's message box (the MeshCore mention convention).
    public func reply(to name: String) {
        guard let chat = openChat else { return }
        let mention = "@[\(name)] "
        let current = drafts[chat] ?? ""
        if !current.hasPrefix(mention) { drafts[chat] = mention + current }
    }

    public func type(_ text: String) {
        guard let chat = openChat else { return }
        drafts[chat, default: ""] += text
    }

    /// The `@…` being typed at the end of the open chat's message box, if any.
    public var mentionQuery: String? {
        guard let chat = openChat, let draft = drafts[chat], let at = draft.lastIndex(of: "@") else { return nil }
        let query = draft[draft.index(after: at)...]
        guard !query.contains("["), !query.contains("]"), !query.contains(" ") else { return nil }
        return String(query)
    }

    /// Names for the `@…` being typed: people who wrote in the open chat (most recent first), then contacts.
    public var mentionSuggestions: [String] {
        guard let chat = openChat, let query = mentionQuery else { return [] }
        func matches(_ name: String) -> Bool { query.isEmpty || name.lowercased().hasPrefix(query.lowercased()) }
        var names: [String] = []
        for message in (chats[chat] ?? []).reversed() {
            if case .incoming(let sender) = message.direction, matches(sender), !names.contains(sender) { names.append(sender) }
        }
        names += contacts.map(\.name).filter { matches($0) && !names.contains($0) }.sorted()
        return Array(names.prefix(8))
    }

    /// Completes the `@…` being typed with `@[name] `.
    public func pick(_ name: String) {
        guard let chat = openChat, var draft = drafts[chat], let at = draft.lastIndex(of: "@"), mentionQuery != nil else { return }
        draft.replaceSubrange(at..., with: "@[\(name)] ")
        drafts[chat] = draft
    }

    /// Sends the open chat's message box and empties it.
    public func sendDraft() {
        guard let chat = openChat else { return }
        let text = (drafts[chat] ?? "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, roomLeft(in: chat) >= 0 else { return }  // too long: the radio would cut or refuse it
        drafts[chat] = ""
        send(text)
    }

    /// True when the message mentions my radio's name as `@[name]`.
    public func mentionsMe(_ message: ChatMessage) -> Bool {
        guard case .incoming = message.direction, let me = device?.nodeName, !me.isEmpty else { return false }
        return message.text.contains("@[\(me)]")
    }

    // MARK: Ping

    private var ping: (target: String, names: [String], ids: [Data], tag: UInt32, sentAt: Date, timeout: TimeInterval?, answer: TraceData?, answeredAt: Date?, refusal: PingStatus?)?
    /// Finished pings before the current one, newest first. Memory only.
    private var earlierPings: [PingResult] = []
    public static let pingHistoryLength = 5

    /// The trace path to ping `contact`: its route out, itself, and the route back (Mesh.cpp:41-64).
    private func pingPath(_ contact: Contact) -> (ids: [Data], names: [String]) {
        let size = contact.routeHashSize
        let route = contact.routeHops.map { hops in
            stride(from: 0, to: min(hops * size, contact.routePath.count), by: size).map { contact.routePath.dropFirst($0).prefix(size) }
        } ?? []
        let target = contact.publicKey.prefix(route.isEmpty ? 1 : size)
        let ids = route + [target] + route.reversed()
        let names = route.map(pathLabel) + [contact.name] + route.reversed().map(pathLabel)
        return (ids, names)
    }

    /// How many packets a ping of `contact` puts on air: mine plus one per hop of the trace path.
    public func pingTransmissions(_ contact: Contact) -> Int { pingPath(contact).ids.count + 1 }

    /// Pings a repeater or room server with a trace. Transmits: the UI asks for confirmation first.
    public func ping(_ name: String) {
        guard let contact = contacts.first(where: { $0.name == name }) else { return }
        guard contact.type == .repeater || contact.type == .room else {
            startPing(target: name, names: [], ids: [], refusal: .cannotPing(name))
            return
        }
        let (ids, names) = pingPath(contact)
        startPing(target: name, names: names, ids: ids, refusal: nil)
    }

    /// The route to ping for a message: the repeaters it came through, from the one I heard outward, and back.
    /// The sender is left out: companions do not pass a ping on. Nil with the reason when there is no route.
    public func pingRoute(of message: ChatMessage) -> (ids: [Data], names: [String], target: String)? {
        guard let view = pathView(of: message), let farthest = view.hops.first else { return nil }
        let out = Array(view.hops.reversed())
        let route = out + out.dropLast().reversed()
        return (route.map(\.id), route.map(\.label), farthest.label)
    }

    /// What a route can be picked from: repeaters and room servers, those heard directly first (a route should start
    /// with one), then by name.
    public var pingRouteChoices: [(name: String, heardDirectly: Bool)] { pingRouteChoices(matching: "") }

    /// The route choices whose name contains `text` (ignoring case and accents), in the same order.
    public func pingRouteChoices(matching text: String) -> [(name: String, heardDirectly: Bool)] {
        contacts.filter { ($0.type == .repeater || $0.type == .room) && Self.name($0.name, matches: text) }
            .map { (name: $0.name, heardDirectly: $0.routeHops == 0 || $0.isNeighbour) }
            .sorted { $0.heardDirectly != $1.heardDirectly ? $0.heardDirectly : $0.name < $1.name }
    }

    /// Pings through the repeaters the user picked, in order, and back the same way, with 4-byte IDs (their keys
    /// are known). Transmits: the UI asks for confirmation first.
    public func pingRoute(_ names: [String]) {
        var picked: [Contact] = []
        for (i, name) in names.enumerated() {
            guard let contact = contacts.first(where: { $0.name == name }) else {
                return startPing(target: "", names: [], ids: [], refusal: .cannotPingRoute("\(name) is not a contact"))
            }
            guard contact.type == .repeater || contact.type == .room else {
                let kind = contact.type == .sensor ? "a sensor" : "a companion"
                return startPing(target: "", names: [], ids: [], refusal: .cannotPingRoute(
                    "\(name) is \(kind): only repeaters and room servers pass a ping on"))
            }
            if i > 0, names[i - 1] == name {
                return startPing(target: "", names: [], ids: [], refusal: .cannotPingRoute(
                    "\(name) twice in a row: a repeater does not pass on a packet it has already passed on"))
            }
            picked.append(contact)
        }
        guard let last = picked.last else { return }
        let route = picked + picked.dropLast().reversed()
        startPing(target: last.name, names: route.map(\.name), ids: route.map { $0.publicKey.prefix(4) }, refusal: nil)
    }

    /// Pings the path of `message` (see `pingRoute`). Transmits: the UI asks for confirmation first.
    public func pingPath(of message: ChatMessage) {
        guard let route = pingRoute(of: message) else {
            let reason = message.details?.hops == 0
                ? "the message came straight from the sender, through no repeater"
                : "its path was not heard"
            startPing(target: "", names: [], ids: [], refusal: .cannotPingRoute(reason))
            return
        }
        startPing(target: route.target, names: route.names, ids: route.ids, refusal: nil)
    }

    private func startPing(target: String, names: [String], ids: [Data], refusal: PingStatus?) {
        if refusal == nil, !connection.isConnected { return }
        if let finished = currentPingResult(at: now()) {
            earlierPings.insert(finished, at: 0)
            earlierPings = Array(earlierPings.prefix(Self.pingHistoryLength - 1))
        }
        let tag = refusal == nil ? UInt32.random(in: 1...UInt32.max) : 0
        ping = (target, names, ids, tag, now(), nil, nil, nil, refusal)
        weakLink = nil
        weakLinkRefusal = nil
        pingOverheard = []
        pingNoAnswerLogged = false
        guard refusal == nil else { return }
        let trace = Self.tracePath(ids)
        Diagnostics.app.notice("ping: sent, \(ids.count, privacy: .public) hops to pass on, \(trace.size, privacy: .public)-byte IDs")
        run { store in
            let timeout = try await store.client.sendTracePath(tag: tag, path: trace.path, hashSize: trace.size)
            if store.ping?.tag == tag { store.ping?.timeout = TimeInterval(timeout) / 1000 }
        }
    }

    /// A trace carries IDs of 1, 2 or 4 bytes only (flags & 3, Mesh.cpp:50): longer IDs are cut to the largest of
    /// those that fits, e.g. a 3-byte mesh's IDs to 2 bytes. A repeater matches any prefix of its key.
    static func tracePath(_ ids: [Data]) -> (path: Data, size: Int) {
        let shortest = ids.map(\.count).min() ?? 1
        let size = shortest >= 4 ? 4 : shortest >= 2 ? 2 : 1
        return (ids.reduce(Data()) { $0 + $1.prefix(size) }, size)
    }

    /// Whether the current ping's "no answer" is already in the diagnostic log.
    @ObservationIgnored private var pingNoAnswerLogged = false

    /// Logs once that the current ping got no answer, and how far an overheard copy said it got (counts only).
    private func logPingNoAnswer() {
        guard !pingNoAnswerLogged, let ping, case .noAnswer = pingStatus(at: now()) else { return }
        pingNoAnswerLogged = true
        Diagnostics.app.notice("ping: no answer after \(self.now().timeIntervalSince(ping.sentAt), format: .fixed(precision: 0), privacy: .public) s; last copy overheard: passed on by \(self.pingOverheard.count, privacy: .public) of \(ping.ids.count, privacy: .public)")
    }

    private func traceArrived(_ trace: TraceData) {
        if weakLink?.current?.tag == trace.tag { weakLinkPieceAnswered(trace); return }
        guard let sentAt = ping?.sentAt, ping?.tag == trace.tag, ping?.answer == nil else { return }
        ping?.answer = trace
        ping?.answeredAt = now()
        Diagnostics.app.notice("ping: answered after \(self.now().timeIntervalSince(sentAt), format: .fixed(precision: 1), privacy: .public) s")
    }

    public func pingStatus(at date: Date) -> PingStatus? {
        guard let ping else { return nil }
        if let refusal = ping.refusal { return refusal }
        if let answer = ping.answer, let at = ping.answeredAt {
            let stops = ["me"] + ping.names + ["me"]
            let snrs = answer.snrs + [answer.finalSNR]
            let weakest = Set(ping.ids).count > 1 ? snrs.indices.min { snrs[$0] < snrs[$1] } : nil
            let hops = zip(zip(stops, stops.dropFirst()), snrs).enumerated().map { i, hop in
                (from: hop.0.0, to: hop.0.1, snr: hop.1, weakest: i == weakest)
            }
            return .answered(ping.target, roundTrip: at.timeIntervalSince(ping.sentAt), hops: hops)
        }
        if let timeout = ping.timeout, date.timeIntervalSince(ping.sentAt) > timeout { return .noAnswer(ping.target) }
        return .waiting(ping.target)
    }

    /// True while the last ping waits for its answer (the UI does not start another meanwhile).
    public func isPingWaiting(at date: Date) -> Bool {
        if case .waiting = pingStatus(at: date) { true } else { false }
    }

    /// The last finished pings, newest first (at most `pingHistoryLength`).
    public func pingHistory(at date: Date) -> [PingResult] {
        Array(((currentPingResult(at: date).map { [$0] } ?? []) + earlierPings).prefix(Self.pingHistoryLength))
    }

    private func currentPingResult(at date: Date) -> PingResult? {
        switch pingStatus(at: date) {
        case .answered(let name, _, let hops): PingResult(target: name, lowestSNR: hops.map(\.snr).min())
        case .noAnswer(let name): PingResult(target: name, lowestSNR: nil)
        default: nil
        }
    }

    // MARK: Ping progress

    /// SNRs of the hops so far, from the longest overheard copy of the current ping. Memory only.
    private var pingOverheard: [Double] = []

    /// A trace passed on by a repeater: tag, auth, flags, route in the payload; one SNR per hop so far in the path
    /// (Mesh.cpp:41-64, sendDirect).
    private func overheardTrace(_ raw: Data) {
        guard let ping, ping.refusal == nil, ping.answer == nil,
              let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == 0x09,
              packet.routeType == .direct, packet.payload.count >= 4 else { return }
        let tag = packet.payload.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * $1.offset) }
        guard tag == ping.tag, packet.path.count > pingOverheard.count else { return }
        pingOverheard = packet.path.map { Double(Int8(bitPattern: $0)) / 4 }
        Diagnostics.app.notice("ping: copy overheard, passed on by \(packet.path.count, privacy: .public) of \(ping.ids.count, privacy: .public)")
    }

    public enum HopProgress: Sendable, Equatable {
        case snr(Double)
        case notHeard
    }

    /// The last repeater an overheard copy of the current ping told about, while it waits or after no answer.
    public func pingReached(at date: Date) -> String? {
        guard let ping, !pingOverheard.isEmpty, pingOverheard.count <= ping.names.count else { return nil }
        switch pingStatus(at: date) {
        case .waiting, .noAnswer: return ping.names[pingOverheard.count - 1]
        default: return nil
        }
    }

    /// The route drawing: every hop of the current ping with its SNR, or not heard. Only what is known: the answer,
    /// or after no answer the hops an overheard copy told about. Empty while waiting, and when nothing was heard.
    public func pingProgress(at date: Date) -> [(from: String, to: String, state: HopProgress)] {
        guard let ping, ping.refusal == nil else { return [] }
        let known: [Double]
        switch pingStatus(at: date) {
        case .answered: known = ping.answer.map { $0.snrs + [$0.finalSNR] } ?? []
        case .noAnswer where !pingOverheard.isEmpty: known = pingOverheard
        default: return []
        }
        let stops = ["me"] + ping.names + ["me"]
        return zip(stops, stops.dropFirst()).enumerated().map { i, hop in
            (from: hop.0, to: hop.1, state: i < known.count ? .snr(known[i]) : .notHeard)
        }
    }

    // MARK: Weak link

    private struct WeakLinkPiece {
        var tag: UInt32
        var sentAt: Date
        var timeout: TimeInterval?
    }
    /// The route out of the ping being split (IDs and names, nearest first), the answered pieces' lowest SNR, and
    /// the piece waiting for its answer. Memory only.
    private var weakLink: (ids: [Data], names: [String], answered: [Double], current: WeakLinkPiece?)?

    /// The route out of the last ping (IDs and names, nearest first): the first half of its out-and-back route.
    private var lastPingRouteOut: (ids: [Data], names: [String]) {
        guard let ping else { return ([], []) }
        let half = (ping.ids.count + 1) / 2
        return (Array(ping.ids.prefix(half)), Array(ping.names.prefix(half)))
    }

    /// Why the weak link of the last ping can't be looked for (nil = it can).
    public func weakLinkUnavailable(at date: Date) -> String? {
        switch pingStatus(at: date) {
        case .noAnswer(let target):
            if lastPingRouteOut.ids.count < 2 {
                return "the ping went through one repeater only, so the weak link is between me and \(target)"
            }
            return nil
        case .answered: return "the last ping answered"
        case .waiting: return "the ping is still waiting for its answer"
        default: return "no ping without an answer"
        }
    }

    /// The most packets finding the weak link can put on air: piece k (1…n-1) sends 2k.
    public func weakLinkMaxTransmissions() -> Int {
        let n = lastPingRouteOut.ids.count
        return n * (n - 1)
    }

    /// Pings shorter pieces of the last ping's route until one gets no answer. Transmits: the UI asks first.
    public func findWeakLink() {
        if let reason = weakLinkUnavailable(at: now()) {
            weakLinkRefusal = reason
            weakLink = nil
            return
        }
        guard connection.isConnected else { return }
        weakLinkRefusal = nil
        let out = lastPingRouteOut
        weakLink = (out.ids, out.names, [], nil)
        sendWeakLinkPiece()
    }

    /// Why the last "find the weak link" did nothing.
    private var weakLinkRefusal: String?

    private func sendWeakLinkPiece() {
        guard let link = weakLink else { return }
        let k = link.answered.count + 1
        let ids = Array(link.ids.prefix(k)) + link.ids.prefix(k - 1).reversed()
        let tag = UInt32.random(in: 1...UInt32.max)
        weakLink?.current = WeakLinkPiece(tag: tag, sentAt: now(), timeout: nil)
        let trace = Self.tracePath(ids)
        run { store in
            let timeout = try await store.client.sendTracePath(tag: tag, path: trace.path, hashSize: trace.size)
            if store.weakLink?.current?.tag == tag { store.weakLink?.current?.timeout = TimeInterval(timeout) / 1000 }
        }
    }

    private func weakLinkPieceAnswered(_ trace: TraceData) {
        guard let link = weakLink else { return }
        weakLink?.answered.append((trace.snrs + [trace.finalSNR]).min() ?? trace.finalSNR)
        weakLink?.current = nil
        // The full route got no answer: pieces 1…n-1 are tried, the last link is what is left.
        if link.answered.count + 1 < link.ids.count - 1 { sendWeakLinkPiece() }
    }

    /// Progress and result of finding the weak link; nil when it was never asked for.
    public func weakLinkReport(at date: Date) -> (report: WeakLinkReport?, nothingToFind: String?) {
        if let reason = weakLinkRefusal { return (nil, reason) }
        guard let link = weakLink else { return (nil, nil) }
        var pieces = link.answered.enumerated().map { (name: link.names[$0.offset], state: WeakLinkReport.PieceState.answered(lowestSNR: $0.element)) }
        var verdict: WeakLinkReport.Verdict?
        if let current = link.current {
            let name = link.names[pieces.count]
            if let timeout = current.timeout, date.timeIntervalSince(current.sentAt) > timeout {
                pieces.append((name, .noAnswer))
                verdict = .between(pieces.count == 1 ? "me" : link.names[pieces.count - 2], name)
            } else {
                pieces.append((name, .waiting))
            }
        } else {
            verdict = .lastOrOneOff(link.names[link.names.count - 2], link.names[link.names.count - 1])
        }
        return (WeakLinkReport(pieces: pieces, verdict: verdict), nil)
    }

    // MARK: Spot finder

    /// True while the spot finder is open: the radio is asked every 3 seconds.
    public private(set) var spotFinderOpen = false
    /// Noise floor readings while the finder is open, last 5 minutes. Memory only.
    public private(set) var liveNoise: [(date: Date, dBm: Int)] = []
    @ObservationIgnored private var lastLivePoll: Date?
    @ObservationIgnored private var spotFinderOpenedAt: Date?
    private var packetBaseline: PacketStats?
    private var packetLatest: PacketStats?
    static let liveInterval: TimeInterval = 3
    static let liveWindow: TimeInterval = 5 * 60

    public func openSpotFinder() {
        guard capabilities.supports(.discoveryAndStats) else { return }
        spotFinderOpen = true
        spotFinderOpenedAt = now()
        packetBaseline = nil
        packetLatest = nil
        pollLive()
    }

    public func closeSpotFinder() {
        spotFinderOpen = false
    }

    private func pollLive() {
        guard connection.isConnected else { return }
        lastLivePoll = now()
        runReading("spot finder") { store in
            let stats = try await store.client.radioStats()
            let packets = try await store.client.packetStats()
            let date = store.now()
            store.liveNoise.append((date, Int(stats.noiseFloor)))
            store.liveNoise.removeAll { date.timeIntervalSince($0.date) > Self.liveWindow }
            if store.packetBaseline == nil { store.packetBaseline = packets }
            store.packetLatest = packets
        }
    }

    public func spotFinderReport(at date: Date) -> SpotFinderReport {
        var latest: [String: (date: Date, snr: Double)] = [:]
        let rowLabel = directRowLabels(since: date.addingTimeInterval(-Self.directWindow))
        for entry in heardLog where date.timeIntervalSince(entry.date) < Self.liveWindow {
            guard let relay = entry.relay else { continue }
            let key = rowLabel(relay)
            if latest[key].map({ $0.date <= entry.date }) ?? true { latest[key] = (entry.date, entry.snr) }
        }
        let best = latest.max { ($0.value.snr, $1.key) < ($1.value.snr, $0.key) }
        let base = packetBaseline, last = packetLatest
        var first: [String: Double] = [:]
        for entry in heardLog where entry.date >= (spotFinderOpenedAt ?? .distantFuture) {
            guard let relay = entry.relay else { continue }
            let key = rowLabel(relay)
            if first[key] == nil { first[key] = entry.snr }
        }
        let all = latest.map { (label: $0.key, snr: $0.value.snr, firstSNR: first[$0.key]) }.sorted { ($0.snr, $1.label) > ($1.snr, $0.label) }
        return SpotFinderReport(
            noiseFloor: liveNoise.last?.dBm, best: best.map { ($0.key, $0.value.snr) }, repeatersHeard: latest.count, repeaters: all,
            received: Int(last?.received ?? 0) - Int(base?.received ?? 0),
            errors: Int(last?.receiveErrors ?? 0) - Int(base?.receiveErrors ?? 0))
    }

    // MARK: Airtime

    /// Counter samples, oldest first, at most one per minute, kept for one hour. Memory only.
    private var airtimeSamples: [(date: Date, tx: UInt32, rx: UInt32, noise: Int16)] = []
    static let airtimeWindow: TimeInterval = 60 * 60
    static let airtimeInterval: TimeInterval = 60

    /// Periodic work (the UI calls it every few seconds): reads the radio's counters once a minute.
    public func tick() {
        retryReconnection()
        logPingNoAnswer()
        guard connection.isConnected, capabilities.supports(.discoveryAndStats) else { return }
        if spotFinderOpen, lastLivePoll.map({ now().timeIntervalSince($0) >= Self.liveInterval }) ?? true { pollLive() }
        if let last = airtimeSamples.last, now().timeIntervalSince(last.date) < Self.airtimeInterval { return }
        sampleAirtime()
    }

    private func sampleAirtime() {
        runReading("airtime") { store in
            let stats = try await store.client.radioStats()
            let date = store.now()
            store.airtimeSamples.append((date, stats.txAirSeconds, stats.rxAirSeconds, stats.noiseFloor))
            store.airtimeSamples.removeAll { date.timeIntervalSince($0.date) > Self.airtimeWindow }
        }
    }

    /// Noise floor readings of the last hour, oldest first (one a minute).
    public var noiseHistory: [(date: Date, dBm: Int)] { airtimeSamples.map { ($0.date, Int($0.noise)) } }

    /// nil until two samples a minute apart exist ("measuring").
    public func airtimeReport() -> AirtimeReport? {
        guard let latest = airtimeSamples.last,
              let base = airtimeSamples.first(where: { latest.date.timeIntervalSince($0.date) <= Self.airtimeWindow }),
              latest.date.timeIntervalSince(base.date) >= Self.airtimeInterval
        else { return nil }
        let seconds = latest.date.timeIntervalSince(base.date)
        let tx = Int(latest.tx) - Int(base.tx)
        let rx = Int(latest.rx) - Int(base.rx)
        var limit: Double?
        if let radio = device?.radio {
            // Whole channel inside 869.4-869.65 MHz: centre +- half the bandwidth (ERC 70-03 Annex 1, h1.7).
            let low = Double(radio.frequencyKHz) - Double(radio.bandwidthHz) / 2000
            let high = Double(radio.frequencyKHz) + Double(radio.bandwidthHz) / 2000
            if low >= 869_400, high <= 869_650 { limit = 10 }
        }
        return AirtimeReport(
            minutes: Int((seconds / 60).rounded()), myAirSeconds: tx, myPercent: Double(tx) / seconds * 100,
            channelBusyPercent: Double(rx) / seconds * 100, noiseFloor: Int(latest.noise), limitPercent: limit)
    }

    // MARK: Discovery

    /// The current discovery: my tag, when it was sent, answers by key. Memory only.
    private var discovery: (tag: UInt32, sentAt: Date, answers: [Data: (heardMe: Double, snr: Double)])?
    /// Answers arrive within seconds (random delay, simple_repeater MyMesh.cpp:815); after this, "no answers".
    public static let discoveryWait: TimeInterval = 60

    /// Sends one zero-hop discovery request for repeaters. Transmits: the UI asks for confirmation first.
    public func discoverRepeaters() {
        guard connection.isConnected, capabilities.supports(.discoveryAndStats) else { return }
        let tag = UInt32.random(in: 1...UInt32.max)
        discovery = (tag, now(), [:])
        run { store in try await store.client.sendControlData(Discovery.request(tag: tag)) }
    }

    /// Only answers carrying my tag count: the radio passes on every answer it hears.
    private func discoveryAnswer(_ payload: Data, snr: Double) {
        guard let answer = Discovery.answer(payload), answer.tag == discovery?.tag else { return }
        discovery?.answers[answer.publicKey] = (answer.heardMe, snr)
        noteRelay(answer.publicKey, hops: 0)  // it heard my request and I heard its answer: direct
    }

    /// A repeater (or room server) seen at `hops` from me, by ID or key prefix; ignored if the prefix matches
    /// several contacts (1-byte IDs are often shared).
    private func noteRelay(_ prefix: Data, hops: Int) {
        let matches = contacts.filter { ($0.type == .repeater || $0.type == .room) && $0.publicKey.prefix(prefix.count) == prefix }
        guard matches.count == 1, let key = matches.first?.publicKey else { return }
        relayHops[key] = min(relayHops[key] ?? hops, hops)
    }

    /// Fewest hops at which repeaters were seen relaying or answering a discovery, by key (map only). Memory only.
    private var relayHops: [Data: Int] = [:]

    /// nil if no discovery was sent since connecting.
    public func discoveryStatus(at date: Date) -> DiscoveryStatus? {
        guard let discovery else { return nil }
        if discovery.answers.isEmpty {
            return date.timeIntervalSince(discovery.sentAt) >= Self.discoveryWait ? .noAnswers : .waiting
        }
        return .answers(discovery.answers.map { key, values in
            let name = contacts.first { $0.publicKey.prefix(key.count) == key }?.name
                ?? "unknown repeater (ID \(String(format: "%02x", key.first ?? 0)))"
            return DiscoveredRepeater(label: name, theyHearMe: values.heardMe, iHearThem: values.snr)
        }.sorted { ($0.theyHearMe, $1.label) > ($1.theyHearMe, $0.label) })
    }

    // MARK: Environment

    static let directWindow: TimeInterval = 60 * 60
    static let activityWindow: TimeInterval = 10 * 60

    private func logEnvironment(_ raw: Data, snr: Double) {
        guard let packet = try? FrameCodec.decodePacket(raw) else { return }
        let date = now()
        let hops = packet.pathLength.isUnknown ? 0 : packet.pathLength.hops
        let isFlood = packet.routeType == .flood || packet.routeType == .transportFlood
        // Flood: the last path ID is the repeater I heard (Mesh.cpp:348-349). Direct-routed packets have their
        // path consumed on the way (Mesh.cpp:335-340), so they say nothing about who I heard.
        let relay = isFlood && hops > 0 ? packet.path.suffix(packet.pathLength.hashSize) : nil
        // Every repeater on a flood path: the last one I heard directly, the one before it 1 hop away, and so on.
        if isFlood, hops > 0, !packet.pathLength.isUnknown {
            let size = packet.pathLength.hashSize
            for index in 0..<hops {
                let start = packet.path.startIndex + index * size
                guard start + size <= packet.path.endIndex else { break }
                noteRelay(Data(packet.path[start..<start + size]), hops: hops - 1 - index)
            }
        }
        var advertKey: Data?
        if packet.payloadType == MeshPacket.payloadTypeAdvert, let advert = try? FrameCodec.decodeAdvert(packet.payload) {
            if hops == 0 { advertKey = advert.publicKey }
            noteHops("key:" + advert.publicKey.map { String(format: "%02x", $0) }.joined(), hops: hops, kind: .advert, key: advert.publicKey)
        }
        heardLog.append((date, packet.payloadType, snr, relay, advertKey))
        heardLog.removeAll { date.timeIntervalSince($0.date) >= Self.directWindow }
    }

    private func noteHops(_ origin: String, hops: Int, kind: FarNode.Kind, key: Data?) {
        if let known = nearestHops[origin], known.hops <= hops { return }
        nearestHops[origin] = (hops, kind, key)
    }

    /// Repeaters heard directly in the last hour, by packets descending.
    public func directRepeaters(at date: Date) -> [DirectRepeater] {
        var groups: [String: [Double]] = [:]
        let rowLabel = directRowLabels(since: date.addingTimeInterval(-Self.directWindow))
        for entry in heardLog where date.timeIntervalSince(entry.date) < Self.directWindow {
            if let relay = entry.relay {
                groups[rowLabel(relay), default: []].append(entry.snr)
            } else if let key = entry.advertKey,
                      let contact = contacts.first(where: { $0.publicKey == key && ($0.type == .repeater || $0.type == .room) }) {
                groups[contact.name, default: []].append(entry.snr)
            }
        }
        return groups.map { DirectRepeater(label: $0.key, packets: $0.value.count, averageSNR: $0.value.reduce(0, +) / Double($0.value.count)) }
            .sorted { ($0.packets, $1.label) > ($1.packets, $0.label) }
    }

    /// The row label of each repeater ID heard since `start`: its contact's name, or "unknown repeater (ID …)".
    /// Repeaters send IDs of 1, 2 or 3 bytes, so one unknown repeater can be heard under several: a shorter ID joins
    /// the longest one when all the longer unknown IDs heard starting with it are one chain (b5, b564, b564fb).
    private func directRowLabels(since start: Date) -> (Data) -> String {
        var unknown = Set<Data>()
        for entry in heardLog where entry.date > start {
            if let relay = entry.relay, relayLabel(relay) == "an unknown repeater" { unknown.insert(relay) }
        }
        return { relay in
            let label = self.relayLabel(relay)
            guard label == "an unknown repeater" else { return label }
            let longer = unknown.filter { $0.count > relay.count && $0.prefix(relay.count) == relay }
            let tips = longer.filter { id in !longer.contains { $0.count > id.count && $0.prefix(id.count) == id } }
            let id = tips.count == 1 ? tips.first! : relay
            return "unknown repeater (ID \(id.map { String(format: "%02x", $0) }.joined()))"
        }
    }

    /// Nodes heard since connecting, each at its fewest hops, top 5 by hops.
    // MARK: Map

    /// Which nodes the map shows.
    public enum MapFilter: String, Sendable, CaseIterable {
        case heardDirectly = "Heard directly"
        case allHeard = "All heard"
        case everything = "Everything the radio knows"
    }

    public var mapFilter: MapFilter = .everything

    /// Fewest hops a node was heard at since connecting (adverts by key, messages by name); nil = not heard.
    public func fewestHops(_ contact: Contact) -> Int? {
        let byKey = nearestHops["key:" + contact.publicKey.map { String(format: "%02x", $0) }.joined()]?.hops
        let byName = nearestHops["name:" + contact.name]?.hops
        return [byKey, byName, relayHops[contact.publicKey]].compactMap { $0 }.min()
    }

    /// Nodes with a position for the map, and how many pass the filter without one. Memory only.
    public func mapNodes() -> (placed: [MapNode], withoutPosition: Int) {
        var placed: [MapNode] = []
        var withoutPosition = 0
        for contact in contacts {
            let hops = fewestHops(contact)
            switch mapFilter {
            case .heardDirectly where hops != 0: continue
            case .allHeard where hops == nil: continue
            default: break
            }
            guard let latitude = contact.latitude, let longitude = contact.longitude else {
                if hops != nil { withoutPosition += 1 }  // heard, but it does not share a position
                continue
            }
            placed.append(MapNode(
                key: contact.publicKey, name: contact.name, type: contact.type, latitude: latitude, longitude: longitude,
                hops: hops, lastHeardSecondsAgo: contact.lastHeard.map { Int(radioNow) - Int($0) }))
        }
        return (placed, withoutPosition)
    }

    public func farthest() -> [FarNode] {
        var byName: [String: FarNode] = [:]
        for (origin, seen) in nearestHops {
            let contact = seen.key.flatMap { key in contacts.first { $0.publicKey == key } }
                ?? (origin.hasPrefix("name:") ? contacts.first { $0.name == String(origin.dropFirst(5)) } : nil)
            let name = contact?.name ?? (origin.hasPrefix("name:") ? String(origin.dropFirst(5))
                : String(origin.dropFirst(4).prefix(8)))
            var km: Int?
            if let lat = device?.latitude, let lon = device?.longitude, let nodeLat = contact?.latitude, let nodeLon = contact?.longitude {
                km = Int(Self.kilometres(lat, lon, nodeLat, nodeLon).rounded())
            }
            let node = FarNode(name: name, hops: seen.hops, kilometres: km, kind: seen.kind)
            if let known = byName[name], known.hops <= node.hops { continue }
            byName[name] = node
        }
        return Array(byName.values.sorted { ($0.hops, $1.name) > ($1.hops, $0.name) }.prefix(5))
    }

    /// Packets heard in the last 10 minutes, by type, in a fixed order; only non-zero.
    public func activity(at date: Date) -> [(label: String, count: Int)] {
        // PAYLOAD_TYPE_* (Packet.h:19-32).
        func label(_ type: UInt8) -> String {
            switch type {
            case 0x04: "adverts"
            case 0x05: "channel messages"
            case 0x02: "direct messages"
            case 0x03: "acks"
            case 0x00, 0x07: "requests"
            case 0x01: "responses"
            case 0x08: "paths"
            default: "other"
            }
        }
        let order = ["adverts", "channel messages", "direct messages", "acks", "requests", "responses", "paths", "other"]
        var counts: [String: Int] = [:]
        for entry in heardLog where date.timeIntervalSince(entry.date) < Self.activityWindow { counts[label(entry.type), default: 0] += 1 }
        return order.compactMap { name in counts[name].map { (name, $0) } }
    }

    /// Great-circle distance (haversine, Earth radius 6371 km).
    static func kilometres(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let (p1, p2) = (lat1 * .pi / 180, lat2 * .pi / 180)
        let dp = (lat2 - lat1) * .pi / 180, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 6371 * 2 * atan2(a.squareRoot(), (1 - a).squareRoot())
    }

    // MARK: Message details

    private func rememberGroupText(_ raw: Data, snr: Double) {
        guard let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == 0x05 else { return }
        recentGroupTexts.append((packet.payload, packet.path, packet.pathLength.hashSize))
        if recentGroupTexts.count > 64 { recentGroupTexts.removeFirst(recentGroupTexts.count - 64) }
        let size = packet.pathLength.hashSize
        let ids = stride(from: 0, to: packet.path.count, by: size).map { Data(packet.path.dropFirst($0).prefix(size)) }
        if groupTextCopies[packet.payload] == nil {
            copyOrder.append(packet.payload)
            if copyOrder.count > Self.copiesKept { groupTextCopies[copyOrder.removeFirst()] = nil }
        }
        groupTextCopies[packet.payload, default: []].append(MessageCopy(path: ids, snr: snr))
    }

    /// Every copy heard of a channel message, grouped by the repeater my radio heard directly, in the order
    /// first heard. Empty when its packet was not heard (e.g. too long for the radio to pass on to the app).
    public func copyGroups(of message: ChatMessage) -> [MessageCopyGroup] {
        guard let key = message.details?.packetKey, let copies = groupTextCopies[key] else { return [] }
        var groups: [MessageCopyGroup] = []
        for copy in copies {
            if let index = groups.firstIndex(where: { $0.lastHop == copy.path.last }) {
                groups[index].copies.append(copy)
            } else {
                groups.append(MessageCopyGroup(lastHop: copy.path.last, copies: [copy]))
            }
        }
        return groups
    }

    /// The repeaters on a path, sender side first, named as in the chat: `Monte › Rocca`.
    public func pathLabel(_ path: [Data]) -> String {
        path.map(relayLabel).joined(separator: " › ")
    }

    /// The name of a repeater ID, as in the chat.
    public func repeaterLabel(_ id: Data) -> String { relayLabel(id) }

    /// The name of a repeater ID on one short line: a shared ID shows its first name and how many others share it.
    public func shortRepeaterLabel(_ id: Data) -> String {
        let names = contacts.filter { ($0.type == .repeater || $0.type == .room) && $0.publicKey.prefix(id.count) == id }
            .map(\.name).sorted()
        return PathView.shortLabel(names: names, id: id)
    }

    /// The path of one copy of a message, for the map.
    public func pathView(of message: ChatMessage, copy: MessageCopy) -> PathView? {
        guard !copy.path.isEmpty, case .incoming(let sender) = message.direction else { return nil }
        return pathView(ids: copy.path, sender: sender, senderKey: nil)
    }

    /// For a channel message: the repeater I heard it from, by matching the packet heard before it
    /// (re-encrypting what the radio delivered; nothing new is decrypted).
    private func path(of m: ChannelMessage) -> [Data] {
        guard !m.pathLength.isUnknown, m.pathLength.hops > 0, let secret = channelSecrets[m.channel] else { return [] }
        let payload = ChannelCrypto.encrypt(secret: secret, timestamp: m.timestamp, text: m.text)
        guard let packet = recentGroupTexts.last(where: { $0.payload == payload }) else { return [] }
        return stride(from: 0, to: packet.path.count, by: packet.hashSize).map { packet.path.dropFirst($0).prefix(packet.hashSize) }
    }

    // MARK: Paths

    /// The path of a message, if its packet was heard.
    public func pathView(of message: ChatMessage) -> PathView? {
        guard let details = message.details, !details.path.isEmpty, case .incoming(let sender) = message.direction else { return nil }
        return pathView(ids: details.path, sender: sender, senderKey: nil)
    }

    /// The path of a packet from `packets()`.
    public func pathView(ofPacket id: Int) -> PathView? {
        guard let entry = heardPackets.first(where: { $0.id == id }), let packet = try? FrameCodec.decodePacket(entry.raw),
              packet.routeType == .flood || packet.routeType == .transportFlood
        else { return nil }
        let size = packet.pathLength.hashSize
        let ids = stride(from: 0, to: packet.path.count, by: size).map { packet.path.dropFirst($0).prefix(size) }
        var senderKey: Data?
        if packet.payloadType == MeshPacket.payloadTypeAdvert { senderKey = (try? FrameCodec.decodeAdvert(packet.payload))?.publicKey }
        let name = senderKey.flatMap { key in contacts.first { $0.publicKey == key }?.name }
        return pathView(ids: ids, sender: name, senderKey: senderKey)
    }

    private func pathView(ids: [Data], sender: String?, senderKey: Data?) -> PathView {
        let senderContact = contacts.first { c in senderKey.map { c.publicKey == $0 } ?? (c.name == sender) }
        let senderPosition = senderContact.flatMap { c in c.latitude.flatMap { lat in c.longitude.map { (lat, $0) } } }
        var previous = senderPosition
        let hops = ids.map { id -> PathView.Hop in
            let candidates = contacts.filter { ($0.type == .repeater || $0.type == .room) && $0.publicKey.prefix(id.count) == id }
            let located = candidates.filter { $0.latitude != nil && $0.longitude != nil }
            var placed: Contact?
            if candidates.count == 1 {
                placed = located.first
            } else if let from = previous {
                placed = located.min { Self.kilometres(from.0, from.1, $0.latitude!, $0.longitude!) < Self.kilometres(from.0, from.1, $1.latitude!, $1.longitude!) }
            }
            if let placed, let lat = placed.latitude, let lon = placed.longitude { previous = (lat, lon) }
            return PathView.Hop(id: id, candidates: candidates, placed: placed)
        }
        let me = device.flatMap { d in d.latitude.flatMap { lat in d.longitude.map { (lat, $0) } } }
        return PathView(sender: sender, senderPosition: senderPosition, hops: hops, myPosition: me)
    }

    /// `via <repeater> · <n> hop(s) · SNR <x>`, `direct from sender · SNR <x>` or `direct route · SNR <x>`.
    public func detailsText(of message: ChatMessage) -> String? {
        guard let details = message.details else { return nil }
        var parts: [String] = []
        switch details.hops {
        case nil: parts.append("direct route")
        case 0: parts.append("direct from sender")
        case let hops?:
            if let hop = details.lastHop { parts.append("via \(relayLabel(hop))") }
            parts.append("\(hops) hop\(hops == 1 ? "" : "s")")
        }
        if let snr = details.snr { parts.append(String(format: "SNR %.1f", snr)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Reception

    /// The radio's clock now, estimated from the offset measured at connection.
    private var radioNow: UInt32 { UInt32(max(0, now().timeIntervalSince1970 + radioClockOffset)) }

    private func countPacket(snr: Double) {
        let date = now()
        packetTimes.append(date)
        packetTimes.removeAll { date.timeIntervalSince($0) >= Reception.window }
        lastPacket = (date, snr)
    }

    /// What the radio has been hearing, as of `date`.
    public func reception(at date: Date) -> Reception {
        var warnings: [String] = []
        if let radio = device?.radio {
            let preset = RadioParameters.euUKNarrow
            if radio.frequencyKHz != preset.frequencyKHz {
                warnings.append(String(
                    format: "frequency %.3f MHz, the EU/UK Narrow preset is %.3f MHz",
                    Double(radio.frequencyKHz) / 1000, Double(preset.frequencyKHz) / 1000))
            }
            if radio.bandwidthHz != preset.bandwidthHz {
                warnings.append(String(
                    format: "bandwidth %.1f kHz, the EU/UK Narrow preset is %.1f kHz",
                    Double(radio.bandwidthHz) / 1000, Double(preset.bandwidthHz) / 1000))
            }
            if radio.spreadingFactor != preset.spreadingFactor {
                warnings.append("spreading factor \(radio.spreadingFactor), the EU/UK Narrow preset is \(preset.spreadingFactor)")
            }
        }
        if connection.isConnected, let since = lastPacket?.date ?? connectedAt,
           date.timeIntervalSince(since) >= Reception.silenceWarning {
            let minutes = Int(Reception.silenceWarning / 60)
            warnings.append("nothing heard for \(minutes) min. If others are active, check antenna, frequency, location")
        }
        return Reception(
            recentPackets: packetTimes.filter { date.timeIntervalSince($0) < Reception.window }.count,
            lastPacket: lastPacket.map { (Int(date.timeIntervalSince($0.date)), $0.snr) },
            warnings: warnings)
    }

    /// Seconds since the radio last heard `contact`, as of `date`; nil if unknown.
    public func lastHeardAge(of contact: Contact, at date: Date) -> Int? {
        guard let heard = contact.lastHeard else { return nil }
        let radioDate = date.timeIntervalSince1970 + radioClockOffset
        return max(0, Int(radioDate) - Int(heard))
    }

    private func upsert(_ frame: ContactFrame) {
        if let index = contacts.firstIndex(where: { $0.publicKey == frame.publicKey }) {
            contacts[index].update(from: frame)
        } else {
            contacts.append(Contact(frame))
            applyHeardAdvert(to: contacts.count - 1)
        }
    }

    /// Every packet the radio receives is logged (firmware Dispatcher.cpp:199), before the radio
    /// processes it. For adverts this gives the hops travelled and the SNR of the last hop.
    private func heard(_ raw: Data, snr: Double) {
        guard let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == MeshPacket.payloadTypeAdvert,
              let advert = try? FrameCodec.decodeAdvert(packet.payload)
        else { return }
        let hops = packet.pathLength.hops
        if let known = heardAdverts[advert.publicKey], known.timestamp == advert.timestamp, known.hops <= hops {
            return  // a repeated copy of an advert already heard with fewer hops
        }
        if let known = heardAdverts[advert.publicKey], known.timestamp > advert.timestamp { return }
        heardAdverts[advert.publicKey] = (advert.timestamp, hops, snr)
        if let index = contacts.firstIndex(where: { $0.publicKey == advert.publicKey }) {
            applyHeardAdvert(to: index)
        }
    }

    private func applyHeardAdvert(to index: Int) {
        guard let heard = heardAdverts[contacts[index].publicKey] else { return }
        contacts[index].lastAdvertHops = heard.hops
        contacts[index].lastAdvertSNR = heard.snr
    }

    private func receive(_ response: Response) {
        switch response {
        case .contactMessage(let m):
            // A message refreshes the sender's lastmod on the radio (BaseChatMesh.cpp:240/294).
            if let index = contacts.firstIndex(where: { $0.publicKey.prefix(6) == m.senderPrefix }) {
                contacts[index].lastHeard = radioNow
            }
            let sender = contacts.first { $0.publicKey.prefix(6) == m.senderPrefix }?.name
                ?? m.senderPrefix.map { String(format: "%02x", $0) }.joined()
            let details = MessageDetails(hops: m.pathLength.isUnknown ? nil : m.pathLength.hops, snr: m.snr)
            if let hops = details.hops { noteHops("name:" + sender, hops: hops, kind: .message, key: nil) }
            var message = ChatMessage(direction: .incoming(sender: sender), text: m.text, details: details)
            message.sentAt = Date(timeIntervalSince1970: TimeInterval(m.timestamp))
            receiveMessage(message, in: .contact(sender))
        case .channelMessage(let m):
            // Channel text is "<sender>: <message>" (firmware BaseChatMesh.cpp:523).
            let parts = m.text.split(separator: ":", maxSplits: 1)
            let (sender, text) = parts.count == 2
                ? (String(parts[0]), parts[1].trimmingCharacters(in: .whitespaces))
                : ("?", m.text)
            let details = MessageDetails(
                hops: m.pathLength.isUnknown ? nil : m.pathLength.hops, snr: m.snr, path: path(of: m),
                packetKey: channelSecrets[m.channel].map { ChannelCrypto.encrypt(secret: $0, timestamp: m.timestamp, text: m.text) })
            if let hops = details.hops { noteHops("name:" + sender, hops: hops, kind: .message, key: nil) }
            var message = ChatMessage(direction: .incoming(sender: sender), text: text, details: details)
            message.sentAt = Date(timeIntervalSince1970: TimeInterval(m.timestamp))
            receiveMessage(message, in: .channel(m.channel))
        default:
            break
        }
    }
}
