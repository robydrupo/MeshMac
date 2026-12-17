import MeshCoreKit
import MeshStore
import SpecKit

/// In-process world for the fast runner: the Store driven as the UI would, the radio replaced by the twin.
@MainActor
public final class TwinWorld: SpecWorld {
    public let tracker = WorkTracker()
    public let clock: TestClock
    public let twin: RadioTwin
    public private(set) var transport: MockTransport
    public private(set) var client: MeshCoreClient
    public private(set) var store: MeshStore
    /// The app's "disk": survives `restarts the app`.
    public let history = InMemoryHistoryStorage()
    /// How long the app waits for an answer (real time). The twin answers at once, so 1 s instead of the app's
    /// 5 s lets a missed answer play out within `settle`'s 2 s.
    static let replyTimeout: Duration = .seconds(1)
    /// First frame log id of the current `WHEN` (the `frame log` projection starts there).
    private var frameLogMark = 0

    /// `startingAt`: the clock's start (demo mode starts it at the real time).
    public init(startingAt seconds: UInt32 = RadioTwin.now) {
        let clock = TestClock(seconds: seconds)
        self.clock = clock
        twin = RadioTwin(clock: clock)
        transport = MockTransport(twin: twin, tracker: tracker)
        client = MeshCoreClient(transport: transport, tracker: tracker, replyTimeout: Self.replyTimeout, clock: { clock.seconds })
        store = MeshStore(client: client, tracker: tracker, history: history, now: { clock.date })
    }

    /// A fresh app on the same disk and radio: reloads the history, then reconnects to the last radio (as the
    /// app does at launch).
    private func restart() async throws {
        store.disconnect()
        try await settle()
        let clock = self.clock
        transport = MockTransport(twin: twin, tracker: tracker)
        client = MeshCoreClient(transport: transport, tracker: tracker, replyTimeout: Self.replyTimeout, clock: { clock.seconds })
        store = MeshStore(client: client, tracker: tracker, history: history, now: { clock.date })
        twin.isVisible = true
        store.connect(to: twin.deviceName)
    }

    public func setUp(radio: RadioSetup?, app: AppGiven?) async throws {
        if let radio { twin.load(radio) }
        defer { twin.startFaults() }
        guard app == .connected else { return }
        guard !twin.deviceName.isEmpty else { throw SetupError("GIVEN app connected needs GIVEN radio with a device") }
        twin.isVisible = true
        store.connect(to: twin.deviceName)
        try await settle()
        guard store.connection == .connected(twin.deviceName) else {
            throw SetupError("could not connect to the twin: \(store.lastError ?? "\(store.connection)")")
        }
    }

    public func perform(_ action: UserAction) async throws {
        twin.clearReceived()
        frameLogMark = store.nextFrameLogID
        switch action {
        case .scans: store.scan()
        case .connects(let name): store.connect(to: name)
        case .disconnects: store.disconnect()
        case .opensChat(.contact(let name)): store.open(.contact(name))
        case .opensChat(.publicChannel): store.open(.publicChannel)
        case .opensChat(.channel(let name)): store.open(try channelChat(name))
        case .sends(let text): store.send(text)
        case .resends(let text):
            let mine = store.openChat.flatMap { store.chats[$0] }?.last {
                if case .outgoing = $0.direction { $0.text == text } else { false }
            }
            if let mine { store.resend(mine.id) }
        case .sendsAdvert(.zeroHop): store.sendAdvert(.zeroHop)
        case .sendsAdvert(.flood): store.sendAdvert(.flood)
        case .leavesApp: store.setAppActive(false)
        case .comesBackToApp: store.setAppActive(true)
        case .scrollsUp: store.setAtLatest(false)
        case .scrollsToLatest: store.setAtLatest(true)
        case .opensNeighbours: break  // a view selection; the projection reads the Store
        case .discoversRepeaters: store.discoverRepeaters()
        case .restartsApp: try await restart()
        case .opensSpotFinder: store.openSpotFinder()
        case .pings(let name): store.ping(name)
        case .findsWeakLink: store.findWeakLink()
        case .pingsRoute(let names): store.pingRoute(names)
        case .pingsPathOfLastMessage(let target):
            let id: ChatID = switch target {
            case .publicChannel: .publicChannel
            case .contact(let name): .contact(name)
            case .channel(let name): try channelChat(name)
            }
            if let last = store.chats[id]?.last(where: { if case .incoming = $0.direction { true } else { false } }) {
                store.pingPath(of: last)
            }
        case .repliesTo(let name): store.reply(to: name)
        case .reactsTo(let sender, let text, let emoji): store.react(to: sender, text: text, emoji: emoji)
        case .addsChannel(let name, let key): store.addChannel(name, key: key)
        case .createsChannel(let name): store.createChannel(name)
        case .removesChannel(let name): store.removeChannel(name)
        case .setsChannelRegion(let channel, let region): store.setChannelRegion(channel, region: region)
        case .opensLink(let link): store.openLink(link)
        case .acceptsLink: store.acceptLink()
        case .filtersMap(let filter):
            store.mapFilter = switch filter {
            case "heard directly": .heardDirectly
            case "all heard": .allHeard
            default: .everything
            }
        case .opensRadioSettings: store.readRadioSettings()
        case .applies(let change): store.apply(Self.change(change))
        case .appliesTogether(let changes): store.apply(changes.map(Self.change))
        case .types(let text): store.type(text)
        case .picks(let name): store.pick(name)
        case .sendsDraft: store.sendDraft()
        case .closesSpotFinder: store.closeSpotFinder()
        case .keepsHistory(.publicChannel): store.setKeepHistory(.publicChannel, true)
        case .keepsHistory(.channel(let name)): store.setKeepHistory(try channelChat(name), true)
        case .keepsHistory(.contact): break  // direct messages are always kept
        case .deletesHistory(.publicChannel): store.deleteHistory(.publicChannel)
        case .deletesHistory(.channel(let name)): store.deleteHistory(try channelChat(name))
        case .deletesHistory(.contact(let name)): store.deleteHistory(.contact(name))
        case .closesConversation(let name): store.closeConversation(name)
        }
    }

    public func trigger(_ event: RadioEvent) async throws {
        twin.clearReceived()
        frameLogMark = store.nextFrameLogID
        switch event {
        case .visible(let name): transport.radioVisible(name)
        case .disconnects: transport.radioDropped()
        case .dropsLink: transport.linkDropped()
        default: transport.deliver(twin.apply(event))
        }
    }

    public func advanceTime(seconds: Int) async throws {
        twin.clearReceived()
        frameLogMark = store.nextFrameLogID
        clock.advance(by: seconds)
        store.tick()  // the app's periodic work, as its timer would run it
    }

    /// Waits until every effect of the last step has been processed (no sleeping on a timer).
    public func settle() async throws {
        let tracker = self.tracker
        let settled = await withTaskGroup(of: Bool.self) { group in
            group.addTask { await tracker.waitUntilIdle(); return true }
            group.addTask { try? await Task.sleep(for: .seconds(2)); return false }
            let first = await group.next()!
            group.cancelAll()
            return first
        }
        if !settled { throw SetupError("the app did not settle within 2 s (work still in flight)") }
    }

    /// The projection's lines; a newline inside a line is printed as `\n` (Specs/README.md).
    public func project(_ projection: Projection) async -> [String] {
        await lines(projection).map { $0.replacingOccurrences(of: "\n", with: "\\n") }
    }

    private func lines(_ projection: Projection) async -> [String] {
        switch projection {
        case .status: Printers.status(store)
        case .devices: Printers.devices(store)
        case .device: Printers.device(store)
        case .contacts: Printers.contacts(store)
        case .neighbours: Printers.neighbours(store)
        case .chat(.publicChannel): Printers.chat(store, .publicChannel)
        case .chat(.channel(let name)): (try? channelChat(name)).map { Printers.chat(store, $0) } ?? ["(no channel named \(name))"]
        case .channels: Printers.channels(store)
        case .unread: Printers.unread(store)
        case .directMessages: Printers.directMessages(store)
        case .directRepeaters: Printers.directRepeaters(store)
        case .farthest: Printers.farthest(store)
        case .activity: Printers.activity(store)
        case .discovery: Printers.discovery(store)
        case .airtime: Printers.airtime(store)
        case .spotFinder: Printers.spotFinder(store)
        case .ping: Printers.ping(store)
        case .pingHistory: Printers.pingHistory(store)
        case .pingRouteChoices: store.pingRouteChoices.map { $0.name + ($0.heardDirectly ? "  heard directly" : "") }
        case .weakLink: Printers.weakLink(store)
        case .pingProgress: Printers.pingProgress(store)
        case .contactsSync: [store.contactsSync.rawValue]
        case .draft: Printers.draft(store)
        case .roomLeft: Printers.roomLeft(store)
        case .map: Printers.map(store)
        case .radioSettings: Printers.radioSettings(store)
        case .radioSetting(let name): Printers.radioSetting(store, name)
        case .settingsMessage: Printers.settingsMessage(store)
        case .regionCheck(let name): Printers.regionCheck(store, name)
        case .error: store.lastError.map { [$0] } ?? []
        case .advertStatus: Printers.advertStatus(store)
        case .capabilities: Printers.capabilities(store)
        case .mentionSuggestions: store.mentionSuggestions
        case .mentionsOfMe(.publicChannel): Printers.mentionsOfMe(store, .publicChannel)
        case .mentionsOfMe(.contact(let name)): Printers.mentionsOfMe(store, .contact(name))
        case .mentionsOfMe(.channel(let name)):
            (try? channelChat(name)).map { Printers.mentionsOfMe(store, $0) } ?? ["(no channel named \(name))"]
        case .packets: Printers.packets(store)
        case .node(let name): Printers.node(store, name)
        case .routeOf(let name): Printers.route(store, name)
        case .pathOfLastMessage(.publicChannel): Printers.pathOfLastMessage(store, .publicChannel)
        case .pathOfLastMessage(.contact(let name)): Printers.pathOfLastMessage(store, .contact(name))
        case .pathOfLastMessage(.channel(let name)):
            (try? channelChat(name)).map { Printers.pathOfLastMessage(store, $0) } ?? ["(no channel named \(name))"]
        case .pathOfPacket(let n): Printers.pathOfPacket(store, n)
        case .messageTimes(.publicChannel): Printers.messageTimes(store, .publicChannel)
        case .messageTimes(.contact(let name)): Printers.messageTimes(store, .contact(name))
        case .messageTimes(.channel(let name)):
            (try? channelChat(name)).map { Printers.messageTimes(store, $0) } ?? ["(no channel named \(name))"]
        case .messageCopies(.publicChannel): Printers.messageCopies(store, .publicChannel)
        case .messageCopies(.contact(let name)): Printers.messageCopies(store, .contact(name))
        case .messageCopies(.channel(let name)):
            (try? channelChat(name)).map { Printers.messageCopies(store, $0) } ?? ["(no channel named \(name))"]
        case .newMessages(.publicChannel): Printers.newMessages(store, .publicChannel)
        case .newMessages(.contact(let name)): Printers.newMessages(store, .contact(name))
        case .newMessages(.channel(let name)):
            (try? channelChat(name)).map { Printers.newMessages(store, $0) } ?? ["(no channel named \(name))"]
        case .messageDetails(.publicChannel): Printers.messageDetails(store, .publicChannel)
        case .messageDetails(.contact(let name)): Printers.messageDetails(store, .contact(name))
        case .messageDetails(.channel(let name)):
            (try? channelChat(name)).map { Printers.messageDetails(store, $0) } ?? ["(no channel named \(name))"]
        case .chat(.contact(let name)): Printers.chat(store, .contact(name))
        case .reactions(.publicChannel): Printers.reactions(store, .publicChannel)
        case .reactions(.contact(let name)): Printers.reactions(store, .contact(name))
        case .reactions(.channel(let name)):
            (try? channelChat(name)).map { Printers.reactions(store, $0) } ?? ["(no channel named \(name))"]
        case .radioReceives: twin.received
        case .linkOffer: Printers.linkOffer(store)
        case .channelLink(let name): store.channelLink(name).map { [$0] } ?? ["(no channel named \(name))"]
        case .frameLog: Printers.frameLog(store, since: frameLogMark)
        case .reception: Printers.reception(store)
        case .lastHeard: Printers.lastHeard(store)
        }
    }
}

extension TwinWorld {
    /// Scenario vocabulary → the Store's change.
    static func change(_ change: SettingChange) -> MeshStore.Change {
        switch change {
        case .airtimeLimit(let p): .airtimeLimit(percent: p)
        case .locationSharing(let on): .locationSharing(on)
        case .transmitPower(let dBm): .transmitPower(dBm: dBm)
        case .autoAddAll: .autoAddAll
        case .autoAdd(let types, let hops): .autoAdd(types: types, upToHops: hops)
        case .replaceOldestWhenFull(let on): .replaceOldestWhenFull(on)
        case .pathHashSize(let bytes): .pathHashSize(bytes: bytes)
        case .defaultRegion(let name): .defaultRegion(name)
        }
    }

    func channelChat(_ name: String) throws -> ChatID {
        guard let slot = store.channels.first(where: { $0.name == name }) else { throw SetupError("no channel named \(name)") }
        return .channel(slot.index)
    }
}

struct SetupError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}
