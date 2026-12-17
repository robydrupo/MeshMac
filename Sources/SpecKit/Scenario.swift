/// One `SCENARIO` block of a `.scenario` file. Vocabulary: `Specs/README.md`.
public struct Scenario: Sendable, Equatable {
    public var title: String
    /// Path of the `.scenario` file it comes from.
    public var file: String
    /// Line of the `SCENARIO` keyword (1-based).
    public var line: Int
    public var tags: [String]
    public var radio: RadioSetup?
    public var app: AppGiven?
    public var steps: [Step]

    public init(
        title: String, file: String, line: Int, tags: [String] = [],
        radio: RadioSetup? = nil, app: AppGiven? = nil, steps: [Step] = []
    ) {
        self.title = title
        self.file = file
        self.line = line
        self.tags = tags
        self.radio = radio
        self.app = app
        self.steps = steps
    }
}

/// Node kind in the spec vocabulary. Deliberately independent of the app's own types:
/// scenarios describe behaviour, the adapter maps them onto whatever implementation exists.
public enum NodeType: String, Sendable, Equatable, CaseIterable {
    case companion
    case repeater
    case room
}

/// `GIVEN radio` block.
public struct RadioSetup: Sendable, Equatable {
    public var device: DeviceSetup?
    public var contacts: [ContactSetup]
    /// `queued channel message from=<name> "<text>"`: waiting in the radio's queue (public channel).
    public var queuedChannelMessages: [QueuedMessage]
    /// `drops the link after the next message`: it receives the next message, then the link drops before its answer.
    public var dropsLinkAfterNextMessage = false
    /// `drops the link during the next message`: it receives the next message, but the link drops before the write
    /// completes (macOS reports the write as failed).
    public var dropsLinkDuringNextMessage = false
    /// `fails the first reconnection`: the first attempt to reconnect after a disconnection fails.
    public var failsFirstReconnection = false
    /// `misses the next stats request`: no answer to the first GET_STATS after the GIVEN steps.
    public var missesNextStatsRequest = false
    /// `answers the next stats request late`: the answer to the first GET_STATS after the GIVEN steps comes only
    /// after the app has given up, just before the answer to the next command.
    public var answersNextStatsRequestLate = false
    /// `channel <slot> <name>`: channel slots in use besides slot 0 (Public).
    public var channels: [ChannelSetup]
    /// `send timeout=<n>s`: the timeout the radio gives for each direct message it sends.
    public var sendTimeoutSeconds: Int?
    /// `airtime tx=<s> rx=<s>`: the radio's airtime counters since boot.
    public var airtime: Airtime?
    /// `packets received=<n> errors=<n>`: the radio's packet counters since boot.
    public var packets: PacketCounters?
    /// `settings [airtime=<factor>] [share-location=yes|no] [max-contacts=<n>]`
    public var settings: SettingsSetup?

    public init(
        device: DeviceSetup? = nil, contacts: [ContactSetup] = [], queuedChannelMessages: [QueuedMessage] = [],
        channels: [ChannelSetup] = []
    ) {
        self.device = device
        self.contacts = contacts
        self.queuedChannelMessages = queuedChannelMessages
        self.channels = channels
    }
}

public struct Airtime: Sendable, Equatable {
    public var tx: Int
    public var rx: Int
    /// Noise floor, dBm; nil = default.
    public var noise: Int?
    public init(tx: Int, rx: Int, noise: Int? = nil) {
        self.tx = tx
        self.rx = rx
        self.noise = noise
    }
}

public struct SettingsSetup: Sendable, Equatable {
    public var airtimeFactor: Double?
    public var shareLocation: Bool?
    public var maxContacts: Int?
    /// `max-channels=<n>`: channel slots on the radio (default 40).
    public var maxChannels: Int?
    /// Default region (flood scope) name; nil = none.
    public var region: String?
    /// `replace-oldest=yes`: auto-add replaces the oldest contact when the list is full (default no).
    public var replaceOldest: Bool?
    public init(airtimeFactor: Double? = nil, shareLocation: Bool? = nil, maxContacts: Int? = nil, region: String? = nil) {
        self.region = region
        self.airtimeFactor = airtimeFactor
        self.shareLocation = shareLocation
        self.maxContacts = maxContacts
    }
}

public enum SettingChange: Sendable, Equatable {
    case airtimeLimit(percent: Int)
    case locationSharing(Bool)
    case transmitPower(dBm: Int)
    case autoAddAll
    /// Types among companions, repeaters, rooms, sensors.
    case autoAdd(types: [String], upToHops: Int)
    /// `when full replace the oldest` (true) / `when full stop adding` (false).
    case replaceOldestWhenFull(Bool)
    case pathHashSize(bytes: Int)
    /// nil = none (clear).
    case defaultRegion(String?)
}

public struct PacketCounters: Sendable, Equatable {
    public var received: Int
    public var errors: Int
    public init(received: Int, errors: Int) {
        self.received = received
        self.errors = errors
    }
}

public struct ChannelSetup: Sendable, Equatable {
    public var slot: Int
    public var name: String
    /// 32 hex characters; nil = the hashtag key of "#name", or a fictional private key.
    public var key: String?

    public init(slot: Int, name: String, key: String? = nil) {
        self.slot = slot
        self.name = name
        self.key = key
    }
}

public struct QueuedMessage: Sendable, Equatable {
    public var from: String
    public var text: String

    public init(from: String, text: String) {
        self.from = from
        self.text = text
    }
}

/// `device name=<name> key=<short hex> [freq=<MHz>]`
public struct DeviceSetup: Sendable, Equatable {
    public var name: String
    public var key: String
    /// Radio frequency in MHz; nil = the default (869.618).
    public var frequencyMHz: Double?
    /// My radio's position; nil = not set.
    public var latitude: Double?
    public var longitude: Double?
    /// Model as reported in DEVICE_INFO; nil = the twin's own.
    public var model: String?
    /// Companion protocol version (FIRMWARE_VER_CODE); nil = 14.
    public var firmware: Int?

    public init(
        name: String, key: String, frequencyMHz: Double? = nil, latitude: Double? = nil, longitude: Double? = nil,
        model: String? = nil, firmware: Int? = nil
    ) {
        self.model = model
        self.firmware = firmware
        self.name = name
        self.key = key
        self.frequencyMHz = frequencyMHz
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// `contact <name> type=<…> path=<n> [lat=<…> lon=<…>] [heard=<n>m|h|d]`
public struct ContactSetup: Sendable, Equatable {
    public var name: String
    public var type: NodeType
    public var path: Int
    public var latitude: Double?
    public var longitude: Double?
    /// How long ago the radio last heard it, in seconds; nil = just now.
    public var heardSecondsAgo: Int?
    /// Start of its public key, in hex (e.g. to give two repeaters the same short ID); nil = any.
    public var key: String?
    /// Repeaters on its route, from my side outward; empty = unspecified.
    public var via: [String] = []
    /// Bytes per repeater ID on its route (`ids=<n> bytes`): 1, 2 or 3.
    public var idSize = 1

    public init(
        name: String, type: NodeType, path: Int, latitude: Double? = nil, longitude: Double? = nil,
        heardSecondsAgo: Int? = nil, key: String? = nil
    ) {
        self.key = key
        self.name = name
        self.type = type
        self.path = path
        self.latitude = latitude
        self.longitude = longitude
        self.heardSecondsAgo = heardSecondsAgo
    }
}

/// `GIVEN app connected` / `GIVEN app disconnected`
public enum AppGiven: Sendable, Equatable {
    case connected
    case disconnected
}

public struct Step: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case user(UserAction)
        case radio(RadioEvent)
        /// `WHEN time passes <n> min`
        /// `WHEN time passes <n> min|s`, in seconds.
        case timePasses(seconds: Int)
        case then(Projection, expected: [String])
    }

    /// Line of the `WHEN`/`THEN` keyword (1-based).
    public var line: Int
    public var kind: Kind

    public init(line: Int, kind: Kind) {
        self.line = line
        self.kind = kind
    }

    public var isWhen: Bool {
        if case .then = kind { return false }
        return true
    }
}

public enum ChatTarget: Sendable, Hashable {
    case contact(String)
    case publicChannel
    /// A channel by name (`channel <name>`).
    case channel(String)
}

public enum AdvertKind: String, Sendable, Equatable {
    case zeroHop = "zero-hop"
    case flood
}

/// `WHEN user …`
public enum UserAction: Sendable, Equatable {
    case scans
    case connects(String)
    case disconnects
    case opensChat(ChatTarget)
    case sends(String)
    /// `resends "<text>"`: my direct message with that text in the open chat, again, as the next attempt.
    case resends(String)
    case sendsAdvert(AdvertKind)
    case opensNeighbours
    /// `leaves the app` / `comes back to the app`: MeshMac goes to the background (or is minimized), then returns.
    case leavesApp
    case comesBackToApp
    /// `scrolls up` / `scrolls to the latest`: in the open chat, away from the newest messages or back to them.
    case scrollsUp
    case scrollsToLatest
    /// `discovers nearby repeaters`: one zero-hop discovery request (confirmed by the user).
    case discoversRepeaters
    /// `opens link "<meshcore:// link>"`: shows what it would add; nothing is written.
    case opensLink(String)
    /// `accepts the link`: adds what the open link offers.
    case acceptsLink
    case opensSpotFinder
    case closesSpotFinder
    /// `pings <name>`: a trace along its route and back (confirmed by the user).
    case pings(String)
    /// `pings path of last message <target>`: a trace along the repeaters that message came through and back.
    case pingsPathOfLastMessage(ChatTarget)
    /// `pings route <name>[,<name>…]`: a trace through repeaters the user picked, in order, and back.
    case pingsRoute([String])
    /// `finds the weak link`: after a ping with no answer, pings shorter pieces of its route (confirmed by the user).
    case findsWeakLink
    case opensRadioSettings
    /// `applies <change>`: a confirmed change of a radio setting.
    case applies(SettingChange)
    /// `applies together <change>; <change>; …`
    case appliesTogether([SettingChange])
    case repliesTo(String)
    /// `reacts to <sender> "<text>" with <emoji>` (`me` = my own message)
    case reactsTo(sender: String, text: String, emoji: String)
    case types(String)
    case picks(String)
    case sendsDraft
    /// `adds channel #<name>` or `adds channel <name> key=<hex>`
    case addsChannel(name: String, key: String?)
    /// `creates channel <name>`
    case createsChannel(String)
    /// `removes channel <name>`
    case removesChannel(String)
    /// `sets channel region <channel> #<region>|none`: the channel's own region (nil = none).
    case setsChannelRegion(channel: String, region: String?)
    /// `filters the map to heard directly|all heard|everything`
    case filtersMap(String)
    /// `restarts the app`: reload the stored history and reconnect to the last radio.
    case restartsApp
    /// `keeps history of <chat>` (a channel)
    case keepsHistory(ChatTarget)
    /// `deletes history of <chat>`
    case deletesHistory(ChatTarget)
    /// `closes conversation <contact>`
    case closesConversation(String)
}

/// `advert <name> type=… path=<n> [snr=…] [lat=… lon=…]`
public struct AdvertSetup: Sendable, Equatable {
    public var name: String
    public var type: NodeType
    public var path: Int
    public var snr: Double?
    public var latitude: Double?
    public var longitude: Double?
    /// Repeaters on the path, in order; empty = unspecified.
    public var via: [String]

    public init(
        name: String, type: NodeType, path: Int,
        snr: Double? = nil, latitude: Double? = nil, longitude: Double? = nil, via: [String] = []
    ) {
        self.via = via
        self.name = name
        self.type = type
        self.path = path
        self.snr = snr
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// `WHEN radio …`
public enum RadioEvent: Sendable, Equatable {
    case visible(String)
    case disconnects
    /// `drops the link`: the link drops; the radio stays in reach but is not seen in a scan.
    case dropsLink
    /// `removes contact <name>`: the radio forgets a contact (e.g. deleted from the phone app).
    case removesContact(String)
    case advert(AdvertSetup)
    /// `message from=<contact> "<text>" [hops=<n> | via=<repeater>[,…] | route=direct] [snr=<x>]`; `hops` nil and
    /// `directRoute` false = unspecified; `via` = came by flood through those repeaters (hops = their count).
    case message(from: String, text: String, hops: Int? = nil, directRoute: Bool = false, snr: Double? = nil, via: [String] = [])
    /// `channel message from=<name> "<text>" [channel=<name>]`; nil channel = Public.
    case channelMessage(from: String, text: String, channel: String? = nil)
    /// `replaces channel <slot> with <name>`: another app writes a different channel into that slot.
    case replacesChannel(slot: Int, name: String)
    /// `delivery ack <text>` (latest attempt) or `delivery ack for attempt <n> <text>` (1 = the first send).
    case deliveryAck(String, attempt: Int? = nil)
    /// `path learned <name> path=<n>`: the radio found a route to that contact.
    case pathLearned(name: String, path: Int)
    /// `replaces contact <name>`: the list was full and the radio replaced that contact with a new node.
    case replacesContact(String)
    /// `reports the contact list is full`: the radio could not add a new node.
    case reportsContactsFull
    /// `hears packet snr=<x>`: a packet between other nodes, not addressed to us.
    /// `toMe`: addressed to my radio.
    case hearsPacket(snr: Double, toMe: Bool = false)
    /// `discovery answer from=<repeater> heard-me=<snr> snr=<snr>`; `mine` false = `overhears …` (someone
    /// else's request).
    case discoveryAnswer(from: String, heardMe: Double, snr: Double, mine: Bool)
    /// `airtime tx=<s> rx=<s>`: the radio's counters move to these values.
    case airtime(Airtime)
    /// `packets received=<n> errors=<n>`: the radio's packet counters move to these values.
    case packets(PacketCounters)
    /// `ping answer snr=<x>,<y>,…`: my ping came back, SNR at each hop then mine.
    case pingAnswer([Double])
    /// `hears my ping snr=…` / `hears someone else's ping snr=…`: an overheard copy of a trace, with the SNRs it
    /// carries so far (one per hop).
    case hearsPing(snrs: [Double], mine: Bool)
    /// `hears my message "<text>" via=<a>[,<b>…]`: a copy of my public message, passed on by those repeaters.
    case hearsMyMessage(text: String, via: [String])
    /// `hears my advert via=<a>[,<b>…]`: a copy of my last flood advert, passed on by those repeaters.
    case hearsMyAdvert(via: [String])
    /// `hears public message from=<name> "<text>" via=… [ids=<n> bytes]`: someone else's public message.
    /// `via` empty = heard straight from the sender; nil channel = Public.
    case hearsPublicMessage(
        from: String, text: String, via: [String], snr: Double? = nil, channel: String? = nil, scoped: Bool = false,
        region: String? = nil, idSize: Int = 1)
}

/// `THEN <projection>`
public enum Projection: Sendable, Hashable {
    case status
    case devices
    case device
    case contacts
    case neighbours
    case chat(ChatTarget)
    case messageDetails(ChatTarget)
    case messageCopies(ChatTarget)
    case unread
    /// `direct messages`: the sidebar's Direct Messages.
    case directMessages
    /// `new messages <chat>`: the open chat's "new messages" mark.
    case newMessages(ChatTarget)
    case radioReceives
    case linkOffer
    case channelLink(String)
    case frameLog
    case reception
    case lastHeard
    case channels
    case directRepeaters
    case farthest
    case activity
    case discovery
    case airtime
    case packets
    case node(String)
    case messageTimes(ChatTarget)
    case pathOfLastMessage(ChatTarget)
    /// `route of <contact>`: the route my radio saved for that contact, from me outward.
    case routeOf(String)
    /// 1-based position in the `packets` list.
    case pathOfPacket(Int)
    case spotFinder
    case ping
    case pingHistory
    case pingRouteChoices
    case weakLink
    case pingProgress
    case contactsSync
    case draft
    case roomLeft
    case map
    case mentionSuggestions
    case mentionsOfMe(ChatTarget)
    case reactions(ChatTarget)
    case radioSettings
    case radioSetting(String)
    case settingsMessage
    case regionCheck(String)
    case error
    case advertStatus
    case capabilities
}

extension Projection: CustomStringConvertible {
    public var description: String {
        switch self {
        case .status: "status"
        case .devices: "devices"
        case .device: "device"
        case .contacts: "contacts"
        case .neighbours: "neighbours"
        case .chat(.publicChannel): "chat public channel"
        case .chat(.channel(let name)): "chat channel \(name)"
        case .messageCopies(.publicChannel): "message copies public channel"
        case .messageCopies(.channel(let name)): "message copies channel \(name)"
        case .messageCopies(.contact(let name)): "message copies \(name)"
        case .newMessages(.publicChannel): "new messages public channel"
        case .newMessages(.channel(let name)): "new messages channel \(name)"
        case .newMessages(.contact(let name)): "new messages \(name)"
        case .messageDetails(.publicChannel): "message details public channel"
        case .messageDetails(.channel(let name)): "message details channel \(name)"
        case .messageDetails(.contact(let name)): "message details \(name)"
        case .channels: "channels"
        case .unread: "unread"
        case .directMessages: "direct messages"
        case .directRepeaters: "direct repeaters"
        case .farthest: "farthest"
        case .activity: "activity"
        case .discovery: "discovery"
        case .airtime: "airtime"
        case .packets: "packets"
        case .node(let name): "node \(name)"
        case .messageTimes(.publicChannel): "message times public channel"
        case .messageTimes(.channel(let name)): "message times channel \(name)"
        case .messageTimes(.contact(let name)): "message times \(name)"
        case .pathOfLastMessage(.publicChannel): "path of last message public channel"
        case .pathOfLastMessage(.channel(let name)): "path of last message channel \(name)"
        case .pathOfLastMessage(.contact(let name)): "path of last message \(name)"
        case .routeOf(let name): "route of \(name)"
        case .pathOfPacket(let n): "path of packet \(n)"
        case .spotFinder: "spot finder"
        case .ping: "ping"
        case .pingHistory: "ping history"
        case .pingRouteChoices: "ping route choices"
        case .weakLink: "weak link"
        case .pingProgress: "ping progress"
        case .contactsSync: "contacts sync"
        case .draft: "draft"
        case .roomLeft: "room left"
        case .map: "map"
        case .radioSettings: "radio settings"
        case .radioSetting(let name): "radio setting \(name)"
        case .settingsMessage: "settings message"
        case .regionCheck(let name): "region check \(name)"
        case .error: "error"
        case .advertStatus: "advert status"
        case .capabilities: "capabilities"
        case .mentionSuggestions: "mention suggestions"
        case .mentionsOfMe(.publicChannel): "mentions of me public channel"
        case .mentionsOfMe(.channel(let name)): "mentions of me channel \(name)"
        case .mentionsOfMe(.contact(let name)): "mentions of me \(name)"
        case .reactions(.publicChannel): "reactions public channel"
        case .reactions(.channel(let name)): "reactions channel \(name)"
        case .reactions(.contact(let name)): "reactions \(name)"
        case .chat(.contact(let name)): "chat \(name)"
        case .radioReceives: "radio receives"
        case .linkOffer: "link offer"
        case .channelLink(let name): "channel link \(name)"
        case .frameLog: "frame log"
        case .reception: "reception"
        case .lastHeard: "last heard"
        }
    }
}
