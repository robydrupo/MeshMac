import Foundation
import MeshCoreKit
import Observation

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
    public internal(set) var device: DeviceInfo?
    public internal(set) var contacts: [Contact] = []
    /// The radio said its contact list is full and a new node was not added (PUSH 0x90); cleared when it adds one.
    public internal(set) var contactsFull = false
    /// Channel slots in use, in slot order.
    public internal(set) var channels: [ChannelSlot] = []
    public internal(set) var chats: [ChatID: [ChatMessage]] = [:]
    /// Conversations hidden from Direct Messages until their next message. In memory only.
    public internal(set) var closedConversations: Set<String> = []
    public private(set) var openChat: ChatID?
    /// Channel slots whose whole history is kept on disk.
    public internal(set) var keptChannels: Set<UInt8> = []
    /// Each channel's own region (slot → region name without "#"): my messages there go out with it, everything
    /// else with the radio's default region. Kept on this Mac; the radio only gets a temporary override per message.
    public internal(set) var channelRegions: [UInt8: String] = [:]
    /// The channel each slot's chat belongs to, as last read from the radio (saved with the history).
    var chatChannelNames: [UInt8: String] = [:]
    /// Incoming messages not yet seen, per chat (only chats with at least one). Memory only.
    public internal(set) var unread: [ChatID: Int] = [:]
    /// The first message of each chat's unread run (where a "new messages" mark goes when the chat is opened).
    @ObservationIgnored var firstUnread: [ChatID: UUID] = [:]
    /// The open chat's "new messages" mark: set when it is opened (or seen again) with unread messages, kept until
    /// another chat is opened.
    public private(set) var newMessages: NewMessagesMark?
    /// The app is in front (not in the background, window not minimized). The UI reports it.
    public private(set) var appActive = true
    /// The open chat is scrolled to its newest messages. The UI reports it.
    public private(set) var atLatest = true
    public var totalUnread: Int { unread.values.reduce(0, +) }
    public internal(set) var lastError: String?
    /// Raw frame log (newest last), capped at `frameLogLimit` entries.
    public internal(set) var frameLog: [FrameLogEntry] = []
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

    @ObservationIgnored let client: MeshCoreClient
    @ObservationIgnored private let tracker: WorkTracker?
    /// The app's clock (injected by tests).
    @ObservationIgnored public let now: @MainActor () -> Date
    /// Radio clock minus app clock, measured at connection (GET_DEVICE_TIME).
    @ObservationIgnored var radioClockOffset: TimeInterval = 0
    /// When the current connection started, for the silence warning.
    var connectedAt: Date?
    /// Times of packets heard in the last `Reception.window`, oldest first.
    var packetTimes: [Date] = []
    var lastPacket: (date: Date, snr: Double)?
    /// Device to reconnect to after an unexpected disconnection.
    @ObservationIgnored private var lastDevice: String?
    @ObservationIgnored private var contactsLastModified: UInt32 = 0
    /// Packets heard in the last hour: type, SNR, and the repeater I heard it from (path ID), or the sender's
    /// key for a zero-hop advert. Memory only.
    @ObservationIgnored var heardLog: [(date: Date, type: UInt8, snr: Double, relay: Data?, advertKey: Data?)] = []
    /// Fewest hops per node heard since connecting (key for adverts, name for messages). Memory only.
    var nearestHops: [String: (hops: Int, kind: FarNode.Kind, key: Data?)] = [:]
    /// Group text packets heard recently (payload, path, ID size), to find how a channel message reached me.
    @ObservationIgnored var recentGroupTexts: [(payload: Data, path: Data, hashSize: Int)] = []
    /// Flooded direct messages heard lately (header bytes, path, when): to find a direct message's path. Memory only.
    @ObservationIgnored var recentDirectTexts: [(dest: UInt8, src: UInt8, path: [Data], at: Date)] = []
    /// Every copy heard of the recent channel packets, by payload (oldest payload first in `copyOrder`).
    var groupTextCopies: [Data: [MessageCopy]] = [:]
    @ObservationIgnored var copyOrder: [Data] = []
    static let copiesKept = 256
    /// Channel keys by slot, to recognise copies of my messages. Memory only: never shown or stored.
    @ObservationIgnored var channelSecrets: [UInt8: Data] = [:]
    /// Newest advert heard per public key: copies of one advert share its timestamp; the fewest hops wins.
    @ObservationIgnored var heardAdverts: [Data: (timestamp: UInt32, hops: Int, snr: Double)] = [:]

    /// Public channel index (spec: channel slots; slot 0 is the public channel).
    static let publicChannelIndex: UInt8 = 0
    static let notConnectedReason = "radio not connected"

    @ObservationIgnored let history: HistoryStorage?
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

    // MARK: State used by the topic files (MeshStore+<topic>.swift; extensions cannot hold stored properties)

    // Echoes
    /// My last advert and the copies of it heard (first path ID and hops of each). Memory only.
    var lastAdvert: (mode: AdvertMode, sentAt: Date, copies: [(firstHop: Data, hops: Int)])?

    // Packets
    /// Raw packets heard since connecting (newest last, capped). Decoded on demand, so names resolve with the
    /// contacts known at display time. Memory only.
    var heardPackets: [(id: Int, date: Date, snr: Double, raw: Data)] = []
    @ObservationIgnored var nextPacketID = 0

    // Settings
    /// Why the last setting change was not applied, if it was not.
    public internal(set) var settingsMessage: String?
    /// The last settings read from the radio. Memory only.
    public internal(set) var settingsReport: RadioSettingsReport?

    // Channels
    /// Channel slots on the radio (DEVICE_INFO).
    public private(set) var channelSlotCount: UInt8 = 0

    // Links
    /// What the last opened `meshcore://` link would add; nil when none is open.
    public internal(set) var linkOffer: LinkOffer?

    // Drafts
    /// The message box of each chat. Memory only.
    public internal(set) var drafts: [ChatID: String] = [:]

    // Ping
    var ping: (target: String, names: [String], ids: [Data], tag: UInt32, sentAt: Date, timeout: TimeInterval?, answer: TraceData?, answeredAt: Date?, refusal: PingStatus?)?
    /// Finished pings before the current one, newest first. Memory only.
    var earlierPings: [PingResult] = []
    /// Whether the current ping's "no answer" is already in the diagnostic log.
    @ObservationIgnored var pingNoAnswerLogged = false
    /// SNRs of the hops so far, from the longest overheard copy of the current ping. Memory only.
    var pingOverheard: [Double] = []
    /// The route out of the ping being split (IDs and names, nearest first), the answered pieces' lowest SNR, and
    /// the piece waiting for its answer. Memory only.
    var weakLink: (ids: [Data], names: [String], answered: [Double], current: WeakLinkPiece?)?
    /// Why the last "find the weak link" did nothing.
    var weakLinkRefusal: String?

    // Signal
    /// True while the spot finder is open: the radio is asked every 3 seconds.
    public internal(set) var spotFinderOpen = false
    /// Noise floor readings while the finder is open, last 5 minutes. Memory only.
    public internal(set) var liveNoise: [(date: Date, dBm: Int)] = []
    @ObservationIgnored var lastLivePoll: Date?
    @ObservationIgnored var spotFinderOpenedAt: Date?
    var packetBaseline: PacketStats?
    var packetLatest: PacketStats?
    /// Counter samples, oldest first, at most one per minute, kept for one hour. Memory only.
    var airtimeSamples: [(date: Date, tx: UInt32, rx: UInt32, noise: Int16)] = []
    /// The current discovery: my tag, when it was sent, answers by key. Memory only.
    var discovery: (tag: UInt32, sentAt: Date, answers: [Data: (heardMe: Double, snr: Double)])?
    /// Fewest hops at which repeaters were seen relaying or answering a discovery, by key (map only). Memory only.
    var relayHops: [Data: Int] = [:]

    // Map
    public var mapFilter: MapFilter = .everything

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
        newMessages = nil
        atLatest = true
        markSeen()
    }

    /// Direct Messages: contacts with messages (not closed) and the open contact chat, newest conversation first.
    public var directConversations: [String] {
        var latest: [String: Date] = [:]
        for (chat, messages) in chats {
            guard case .contact(let name) = chat, !closedConversations.contains(name), let last = messages.last else { continue }
            latest[name] = last.receivedAt ?? last.sentAt ?? .distantPast
        }
        if case .contact(let name) = openChat, latest[name] == nil { latest[name] = .distantFuture }
        return latest.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    /// Hides a conversation from Direct Messages until its next message; its history stays.
    public func closeConversation(_ name: String) {
        closedConversations.insert(name)
        // Closing the conversation on screen also leaves it, or the open chat would keep it listed.
        if openChat == .contact(name) { closeChat() }
    }

    /// No chat on screen (e.g. a repeater's details instead): new messages count everywhere.
    public func closeChat() {
        openChat = nil
        newMessages = nil
    }

    /// The app came to the front or went to the background (or its window was minimized).
    public func setAppActive(_ active: Bool) {
        appActive = active
        markSeen()
    }

    /// The open chat is (or no longer is) scrolled to its newest messages. `chat`: the view reporting it; a chat
    /// that is no longer open (its view going away after another opened) is ignored.
    public func setAtLatest(_ latest: Bool, in chat: ChatID? = nil) {
        if let chat, chat != openChat { return }
        atLatest = latest
        markSeen()
    }

    /// Whether I am looking at a chat: open, app in front, at the newest messages.
    func isSeeing(_ chat: ChatID) -> Bool { chat == openChat && appActive && atLatest }

    /// Clears the open chat's count when I am looking at it, leaving a "new messages" mark at the first one.
    private func markSeen() {
        guard let chat = openChat, isSeeing(chat), let count = unread[chat] else { return }
        if newMessages?.chat != chat, let first = firstUnread[chat] {
            newMessages = NewMessagesMark(chat: chat, firstMessage: first, count: count)
        }
        unread[chat] = nil
        firstUnread[chat] = nil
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
                    let deadline = store.now().addingTimeInterval(TimeInterval(sent.timeoutMilliseconds) / 1000)
                    store.update(id, in: chat) {
                        $0.direction = .outgoing(.sent); $0.expectedAcks = [sent.ack]; $0.ackDeadline = deadline
                    }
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

    /// A message of mine in the open direct chat, not delivered, while connected.
    public func canResend(_ message: ChatMessage) -> Bool {
        guard case .contact = openChat, case .connected = connection, message.sentAt != nil else { return false }
        return message.direction == .outgoing(.sent) || message.direction.isUnconfirmed
    }

    /// Sends my direct message again as the next attempt: same text and timestamp, so it is the same message with a new
    /// packet and its own ack (BaseChatMesh.cpp:463-483). Only while it is not delivered. Transmits.
    public func resend(_ id: UUID) {
        guard let chat = openChat, case .contact(let name) = chat,
              let message = chats[chat]?.first(where: { $0.id == id }), canResend(message), let sentAt = message.sentAt,
              let contact = contacts.first(where: { $0.name == name })
        else { return }
        let attempt = message.attempts
        run { store in
            let sent = try await store.client.sendText(
                to: contact.publicKey.prefix(6), text: message.text, timestamp: UInt32(sentAt.timeIntervalSince1970),
                attempt: UInt8(min(attempt, 255)))
            let deadline = store.now().addingTimeInterval(TimeInterval(sent.timeoutMilliseconds) / 1000)
            store.update(id, in: chat) {
                guard $0.direction != .outgoing(.delivered) else { return }
                $0.direction = .outgoing(.sent)
                $0.expectedAcks.append(sent.ack)
                $0.attempts = attempt + 1
                $0.ackDeadline = deadline
            }
        }
    }

    /// Changes one message of a chat, found by id (indices move as messages arrive).
    private func update(_ id: UUID, in chat: ChatID, _ change: (inout ChatMessage) -> Void) {
        guard let index = chats[chat]?.firstIndex(where: { $0.id == id }) else { return }
        change(&chats[chat]![index])
        saveHistory()
    }

    // MARK: Work

    /// Background readings (airtime, Spot Finder): a missed one is logged, not shown; the next one follows soon.
    func runReading(_ what: StaticString, _ work: @escaping @MainActor (MeshStore) async throws -> Void) {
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
    func run(_ work: @escaping @MainActor (MeshStore) async throws -> Void) {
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

    func retryReconnection() {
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
                contactsFull = false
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
    func matchChatsToChannels(slots: some Sequence<UInt8>) {
        var changed = false
        for slot in slots {
            let current = channels.first { $0.index == slot }?.name
            if let previous = chatChannelNames[slot], previous != current {
                let chat = ChatID.channel(slot)
                chats[chat] = nil
                unread[chat] = nil
                firstUnread[chat] = nil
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

    func append(_ message: ChatMessage, to chat: ChatID) {
        var message = message
        if case .incoming = message.direction {
            message.receivedAt = now()
        } else if message.sentAt == nil {
            message.sentAt = now()
        }
        chats[chat, default: []].append(message)
        if case .contact(let name) = chat { closedConversations.remove(name) }
        defer { saveHistory() }
        if case .incoming = message.direction, !isSeeing(chat) {
            if unread[chat] == nil { firstUnread[chat] = message.id }
            unread[chat, default: 0] += 1
        }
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
            // A full list sends this, then CONTACTS_FULL (BaseChatMesh.cpp:176-182): the flag is set again right after.
            contactsFull = false
            upsert(frame)
        case .contactDeleted(let key):
            // The list was full and the radio replaced this contact with a new node (MyMesh.cpp:343-350).
            contacts.removeAll { $0.publicKey == key }
        case .contactsFull:
            contactsFull = true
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
            rememberDirectText(raw)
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
                if let index = messages.firstIndex(where: { $0.expectedAcks.contains(ack) }) {
                    chats[chat]?[index].direction = .outgoing(.delivered)
                }
            }
            saveHistory()
        }
    }


}
