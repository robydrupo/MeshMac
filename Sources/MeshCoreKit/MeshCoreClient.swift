import Foundation

/// What the client reports to the app.
public enum ClientEvent: Sendable, Equatable {
    case bluetoothState(BluetoothState)
    case deviceDiscovered(name: String)
    case disconnected(reason: String?)
    case push(Push)
    /// Every frame exchanged with the radio, for the frame log.
    case frame(FrameDirection, Data)
}

/// Result of connecting: what the startup sequence returned.
public struct ConnectedRadio: Sendable, Equatable {
    public var selfInfo: SelfInfo
    public var deviceInfo: DeviceInfoFrame
    public var contacts: [ContactFrame]
    public var contactsLastModified: UInt32
    /// True when `contacts` are only those changed since the `since` given to `connect`.
    public var contactsAreChanges = false
    /// The radio's number of contacts (CONTACTS_START: the total, not the filtered count, MyMesh.cpp:1240-1243).
    public var contactsTotal: UInt32?
    /// The radio's clock at connection time, seconds since 1970.
    public var radioTime: UInt32
}

public enum ClientError: Error, Sendable, Equatable, CustomStringConvertible {
    case radioError(code: UInt8?)
    case timeout(String)
    case unexpectedReply(String)
    case notConnected
    /// The link dropped while a command was waiting for its answer: the radio may have acted on it.
    case connectionLost
    /// The radio's companion protocol is older than MeshMac needs.
    case firmwareTooOld(protocolVersion: Int)

    public var description: String {
        switch self {
        case .radioError(let code): "radio replied with error \(code.map(String.init) ?? "")"
        case .timeout(let what): "timed out waiting for the reply to \(what)"
        case .unexpectedReply(let what): "unexpected reply: \(what)"
        case .notConnected: "not connected"
        case .connectionLost: "connection lost while waiting for the radio"
        case .firmwareTooOld: "this radio's firmware is too old for MeshMac: update to companion firmware \(Capabilities.minimumRelease) or later"
        }
    }
}

/// Speaks the companion protocol over any `Transport`: one command in flight at a time, replies matched
/// to the command, pushes forwarded as events. Transport-agnostic and UI-agnostic.
public actor MeshCoreClient {
    public nonisolated let events: AsyncStream<ClientEvent>
    private let sink: AsyncStream<ClientEvent>.Continuation
    private let transport: Transport
    private let tracker: WorkTracker?
    private let clock: @Sendable () -> UInt32
    private let replyTimeout: Duration

    private struct Pending {
        var id: Int
        var name: String
        var collected: [Response] = []
        var isLast: (Response) -> Bool
        var continuation: CheckedContinuation<[Response], Error>
        /// Bumped on every reply, so only the newest timeout timer can fire.
        var timer = 0
        /// A reply was dropped as the late answer to an earlier command while this one waited.
        var droppedLateReply = false
    }

    private var pending: Pending?
    /// After a timeout, the late answer may still come (replies carry no request ID): the first reply of the
    /// same kind before `until` is dropped instead of being taken as the answer to the next command.
    private var lateReply: (isLate: (Response) -> Bool, until: ContinuousClock.Instant)?
    private var nextID = 0
    /// Callers waiting for their turn (one command in flight).
    private var queue: [CheckedContinuation<Void, Never>] = []
    private var busy = false

    /// - Parameters:
    ///   - tracker: test hook, see `WorkTracker`.
    ///   - clock: seconds since 1970 for message timestamps.
    public init(
        transport: Transport,
        tracker: WorkTracker? = nil,
        replyTimeout: Duration = .seconds(5),  // spec "best practices": default timeout 5 s
        clock: @escaping @Sendable () -> UInt32 = { UInt32(Date().timeIntervalSince1970) }
    ) {
        (events, sink) = AsyncStream.makeStream(of: ClientEvent.self)
        self.transport = transport
        self.tracker = tracker
        self.clock = clock
        self.replyTimeout = replyTimeout
        Task { await self.consumeTransportEvents() }
    }

    // MARK: Public API

    public nonisolated func startScan() { transport.startScan() }
    public nonisolated func stopScan() { transport.stopScan() }

    /// Connects and runs the startup sequence (spec "connection / startup"). If the startup fails, the link
    /// is closed again, so a new attempt can start from scratch.
    /// - Parameter changedSince: on a reconnection, the radio's key and the time of the last contacts sync: if it is
    ///   the same radio, only contacts changed since then are loaded.
    public func connect(name: String, changedSince: (key: Data, since: UInt32)? = nil) async throws -> ConnectedRadio {
        try await transport.connect(name: name)
        do {
            return try await startup(changedSince: changedSince)
        } catch {
            transport.disconnect()
            throw error
        }
    }

    private func startup(changedSince: (key: Data, since: UInt32)?) async throws -> ConnectedRadio {
        let selfInfo = try await single(.appStart(appName: "MeshMac")) {
            if case .selfInfo(let info) = $0 { info } else { nil }
        }
        let deviceInfo = try await single(.deviceQuery(appVersion: 3)) {
            if case .deviceInfo(let info) = $0 { info } else { nil }
        }
        guard Capabilities(protocolVersion: Int(deviceInfo.firmwareVersion)).isSupported else {
            throw ClientError.firmwareTooOld(protocolVersion: Int(deviceInfo.firmwareVersion))
        }
        let radioTime = try await single(.getDeviceTime) {
            if case .currentTime(let time) = $0 { time } else { nil }
        }
        let since = changedSince.flatMap { $0.key == selfInfo.publicKey ? $0.since : nil }
        let sync = try await contactsSync(since: since)
        return ConnectedRadio(
            selfInfo: selfInfo, deviceInfo: deviceInfo, contacts: sync.contacts, contactsLastModified: sync.lastModified,
            contactsAreChanges: since != nil, contactsTotal: sync.total, radioTime: radioTime)
    }

    public nonisolated func disconnect() { transport.disconnect() }

    public func getContacts(since: UInt32?) async throws -> (contacts: [ContactFrame], lastModified: UInt32) {
        let sync = try await contactsSync(since: since)
        return (sync.contacts, sync.lastModified)
    }

    /// GET_CONTACTS: the contacts (all, or changed since `since`), the newest lastmod, and the radio's total.
    public func contactsSync(since: UInt32?) async throws -> (contacts: [ContactFrame], lastModified: UInt32, total: UInt32?) {
        let replies = try await request(.getContacts(since: since)) {
            if case .endOfContacts = $0 { true } else { false }
        }
        var contacts: [ContactFrame] = []
        var lastmod: UInt32 = since ?? 0
        var total: UInt32?
        for reply in replies {
            switch reply {
            case .contactsStart(let count): total = count
            case .contact(let contact): contacts.append(contact)
            case .endOfContacts(let value): lastmod = value
            default: break
            }
        }
        return (contacts, lastmod, total)
    }

    /// Fetches every queued message (each one is removed from the radio's queue).
    public func syncMessages() async throws -> [Response] {
        var messages: [Response] = []
        while true {
            let reply = try await single(.syncNextMessage) { reply -> Response? in
                switch reply {
                case .contactMessage, .channelMessage, .noMoreMessages: reply
                default: nil
                }
            }
            if case .noMoreMessages = reply { return messages }
            messages.append(reply)
        }
    }

    /// Returns the expected ack code for delivery confirmation.
    /// The timestamp the next message would carry (the app's clock, seconds since 1970).
    public func currentTimestamp() -> UInt32 { clock() }

    /// Returns the ack code the radio expects and the timestamp sent with the message.
    public func sendText(
        to recipientPrefix: Data, text: String, timestamp: UInt32? = nil, attempt: UInt8 = 0
    ) async throws -> (ack: UInt32, timestamp: UInt32, timeoutMilliseconds: UInt32) {
        let timestamp = timestamp ?? clock()
        let command = Command.sendText(type: .plain, attempt: attempt, timestamp: timestamp, recipientPrefix: recipientPrefix, text: text)
        let (ack, timeout): (UInt32, UInt32) = try await single(command) {
            if case .sent(_, let ack, let timeout) = $0 { (ack, timeout) } else { nil }
        }
        return (ack, timestamp, timeout)
    }

    /// Returns the timestamp sent with the message (it is part of the encrypted packet).
    @discardableResult
    public func sendChannelText(channel: UInt8, text: String, timestamp: UInt32? = nil) async throws -> UInt32 {
        let timestamp = timestamp ?? clock()
        try await expectOK(.sendChannelText(channel: channel, timestamp: timestamp, text: text))
        return timestamp
    }

    /// Sets (or, with nil, clears) the region override for the next flood sends. The radio keeps it in memory only.
    public func setFloodScope(key: Data?) async throws {
        try await expectOK(.setFloodScope(key: key))
    }

    /// A channel slot's name and key. The key stays in memory: never print or store it.
    /// Writes a channel slot (the radio saves it). An empty name and a zero key free the slot.
    /// Adds a contact to the radio (or updates the one with that key), with no route yet.
    public func addContact(publicKey: Data, type: AdvertType, name: String) async throws {
        try await expectOK(.addContact(publicKey: publicKey, type: type, name: name))
    }

    public func setChannel(_ index: UInt8, name: String, secret: Data) async throws {
        try await expectOK(.setChannel(index: index, name: name, secret: secret))
    }

    public func getChannel(_ index: UInt8) async throws -> (name: String, secret: Data) {
        try await single(.getChannel(index: index)) {
            if case .channelInfo(_, let name, let secret) = $0 { (name, secret) } else { nil }
        }
    }

    /// The radio's counters (GET_STATS radio): local query, nothing transmitted.
    public func radioStats() async throws -> (noiseFloor: Int16, txAirSeconds: UInt32, rxAirSeconds: UInt32) {
        try await single(.getStats(type: 1)) {
            if case .statsRadio(let noise, _, _, let tx, let rx) = $0 { (noise, tx, rx) } else { nil }
        }
    }

    /// Sends a trace along `path` (one ID per hop); returns the radio's timeout in milliseconds. Transmits.
    public func sendTracePath(tag: UInt32, path: Data, hashSize: Int = 1) async throws -> UInt32 {
        let flags = UInt8(hashSize == 4 ? 2 : hashSize == 2 ? 1 : 0)
        return try await single(.sendTracePath(tag: tag, auth: 0, flags: flags, path: path)) {
            if case .sent(_, let ack, let timeout) = $0, ack == tag { timeout } else { nil }
        }
    }

    /// Sends a setting command and waits for OK. Changes the radio: only on the user's confirmed Apply.
    public func applySetting(_ command: Command) async throws {
        try await expectOK(command)
    }

    /// SELF_INFO again (APP_START), to read settings back after a change.
    public func readSelfInfo() async throws -> SelfInfo {
        try await single(.appStart(appName: "MeshMac")) { if case .selfInfo(let info) = $0 { info } else { nil } }
    }

    /// DEVICE_INFO again (DEVICE_QUERY), to read settings back after a change.
    public func readDeviceInfo() async throws -> DeviceInfoFrame {
        try await single(.deviceQuery(appVersion: 3)) { if case .deviceInfo(let info) = $0 { info } else { nil } }
    }

    public func readDefaultRegion() async throws -> String? {
        let name: String = try await single(.getDefaultFloodScope) { reply -> String? in
            if case .defaultFloodScope(let name, _) = reply { name ?? "" } else { nil }
        }
        return name.isEmpty ? nil : name
    }

    public func readTuning() async throws -> (rxDelay: Double, airtimeFactor: Double) {
        try await single(.getTuningParams) { if case .tuningParams(let rx, let af) = $0 { (rx, af) } else { nil } }
    }

    public func readAutoAdd() async throws -> (config: UInt8, maxHops: UInt8) {
        try await single(.getAutoAddConfig) { if case .autoAddConfig(let c, let h) = $0 { (c, h) } else { nil } }
    }

    /// The radio's settings that are not in SELF_INFO / DEVICE_INFO; only what its firmware supports is asked.
    /// Local queries, nothing transmitted.
    public func readSettings(_ capabilities: Capabilities) async throws -> RadioSettingsReport {
        var report = RadioSettingsReport()
        if capabilities.supports(.airtimeLimit) {
            let tuning = try await readTuning()
            report.rxDelay = tuning.rxDelay
            report.airtimeFactor = tuning.airtimeFactor
        }
        if capabilities.supports(.discoveryAndStats) {
            let autoAdd = try await readAutoAdd()
            report.autoAddConfig = autoAdd.config
            report.autoAddMaxHops = autoAdd.maxHops
        }
        if capabilities.supports(.defaultRegion) { report.defaultScope = try await readDefaultRegion() }
        if capabilities.supports(.battery) {
            report.batteryMillivolts = try await single(.getBattAndStorage) { if case .battAndStorage(let mv, _, _) = $0 { mv } else { nil } }
        }
        return report
    }

    /// The radio's packet counters (GET_STATS packets): local query, nothing transmitted.
    public func packetStats() async throws -> PacketStats {
        try await single(.getStats(type: 2)) { if case .statsPackets(let p) = $0 { p } else { nil } }
    }

    /// Sends a control payload zero-hop (e.g. a discovery request).
    public func sendControlData(_ payload: Data) async throws {
        try await expectOK(.sendControlData(payload))
    }

    public func sendSelfAdvert(_ mode: AdvertMode) async throws {
        try await expectOK(.sendSelfAdvert(mode))
    }

    // MARK: Request / response

    private func expectOK(_ command: Command) async throws {
        _ = try await single(command) { if case .ok = $0 { () } else { nil } }
    }

    /// Sends a command whose reply is one frame, extracted by `extract`.
    private func single<T>(_ command: Command, _ extract: @escaping (Response) -> T?) async throws -> T {
        let replies = try await request(command) { extract($0) != nil }
        guard let last = replies.last, let value = extract(last) else {
            throw ClientError.unexpectedReply(command.name)
        }
        return value
    }

    /// Sends a command and collects responses until `isLast` matches. One command in flight at a time.
    private func request(_ command: Command, until isLast: @escaping (Response) -> Bool) async throws -> [Response] {
        await waitForTurn()
        defer { releaseTurn() }

        nextID += 1
        let id = nextID
        return try await withCheckedThrowingContinuation { continuation in
            pending = Pending(id: id, name: command.name, isLast: isLast, continuation: continuation)
            let frame = FrameCodec.encode(command)
            Diagnostics.frames.notice("\(Diagnostics.summary(frame, outgoing: true), privacy: .public)")
            emit(.frame(.appToRadio, frame))
            Task {
                do {
                    try await self.transport.send(frame)
                } catch TransportError.disconnected {
                    // The link dropped while writing: the radio may have received the command anyway.
                    Diagnostics.frames.error("link lost while writing \(command.name, privacy: .public)")
                    self.fail(id: id, ClientError.connectionLost)
                } catch {
                    Diagnostics.frames.error("send failed: \(String(describing: error), privacy: .public)")
                    self.fail(id: id, error)
                }
            }
            startTimer(id: id)
        }
    }

    /// The timeout counts from the last frame received, not from the command: a long reply (e.g. hundreds
    /// of contacts, one frame each) is fine as long as frames keep coming.
    private func startTimer(id: Int) {
        guard var current = pending, current.id == id else { return }
        current.timer += 1
        pending = current
        let timer = current.timer
        let name = current.name
        Task {
            try? await Task.sleep(for: self.replyTimeout)
            self.expire(id: id, timer: timer, name: name)
        }
    }

    private func expire(id: Int, timer: Int, name: String) {
        guard let current = pending, current.id == id, current.timer == timer else { return }
        Diagnostics.frames.error("no reply to \(name, privacy: .public) in time")
        // A command whose own answer was taken as late got its one answer: none is still to come.
        if !current.droppedLateReply { lateReply = (current.isLast, .now + replyTimeout) }
        fail(id: id, ClientError.timeout(name))
    }

    private func waitForTurn() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { queue.append($0) }
    }

    private func releaseTurn() {
        if queue.isEmpty {
            busy = false
        } else {
            queue.removeFirst().resume()
        }
    }

    private func fail(id: Int, _ error: Error) {
        guard let current = pending, current.id == id else { return }
        pending = nil
        current.continuation.resume(throwing: error)
    }

    // MARK: Incoming

    private func consumeTransportEvents() async {
        for await event in transport.events {
            handle(event)
            tracker.end()
        }
    }

    private func handle(_ event: TransportEvent) {
        switch event {
        case .frame(let data):
            Diagnostics.frames.notice("\(Diagnostics.summary(data, outgoing: false), privacy: .public)")
            emit(.frame(.radioToApp, data))
            guard let frame = try? FrameCodec.decodeRadioFrame(data) else { return }
            switch frame {
            case .push(let push):
                emit(.push(push))
            case .response(let response):
                handle(response)
            }
        case .disconnected(let reason):
            if let current = pending {
                pending = nil
                Diagnostics.frames.error("link lost while waiting for the reply to \(current.name, privacy: .public)")
                current.continuation.resume(throwing: ClientError.connectionLost)
            }
            emit(.disconnected(reason: reason))
        case .deviceDiscovered(let name):
            emit(.deviceDiscovered(name: name))
        case .bluetoothState(let state):
            emit(.bluetoothState(state))
        case .connected:
            break
        }
    }

    private func handle(_ response: Response) {
        if let late = lateReply {
            if ContinuousClock.now > late.until {
                lateReply = nil
            } else if late.isLate(response) {
                lateReply = nil
                Diagnostics.frames.notice("dropped a late reply to an earlier command")
                if var current = pending {
                    current.droppedLateReply = true
                    pending = current
                }
                return
            }
        }
        guard var current = pending else { return }  // unsolicited reply: ignore
        if case .error(let code) = response {
            pending = nil
            current.continuation.resume(throwing: ClientError.radioError(code: code))
            return
        }
        current.collected.append(response)
        if current.isLast(response) {
            pending = nil
            current.continuation.resume(returning: current.collected)
        } else {
            pending = current
            startTimer(id: current.id)
        }
    }

    private func emit(_ event: ClientEvent) {
        tracker.begin()
        sink.yield(event)
    }
}
