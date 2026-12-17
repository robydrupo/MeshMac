import CryptoKit
import Foundation
import MeshCoreKit
import SpecKit

/// Digital twin of the radio. Holds the fictional state from `GIVEN radio`, answers commands with frames
/// built by the codec (layouts from the spec/firmware, see `Specs/codec/frames.md`), turns `WHEN radio …`
/// events into pushes, and records the commands it receives for the `radio receives` projection.
/// Thread-safe: the client calls it from its own actor.
public final class RadioTwin: @unchecked Sendable {
    struct TwinContact {
        var name: String
        var type: NodeType
        var publicKey: Data
        var routeHops: Int?
        var latitude: Double?
        var longitude: Double?
        var lastModified: UInt32
        /// Route bytes (one ID of `routeIDSize` bytes per hop); nil = fictional filler.
        var routePath: Data?
        var routeIDSize = 1
    }

    private let lock = NSLock()
    /// The radio's clock (shared with the app's clock in the twin world).
    public let clock: TestClock
    private var device = DeviceSetup(name: "", key: "")
    private var deviceKey = Data()
    private var contacts: [TwinContact] = []
    private var visible = false
    private var queuedMessages: [Data] = []
    private var dropsLinkAfterNextMessage = false
    private var dropsLinkDuringNextMessage = false
    private var failsFirstReconnection = false
    private enum StatsFault { case none, miss, late }
    /// Loaded from the setup; active only once the GIVEN steps are done (`startFaults`).
    private var setupStatsFault = StatsFault.none
    private var statsFault = StatsFault.none
    /// A late answer, sent just before the answer to the next command.
    private var lateReply: [Data] = []
    private var connections = 0
    /// Expected acks of each direct message I sent, by text: one per attempt, in order.
    private var acks: [String: [UInt32]] = [:]
    /// Timestamp of the first send of each direct message, by text (a resend should repeat it).
    private var firstSendTimestamps: [String: UInt32] = [:]
    private var nextAck: UInt32 = 0x1000_0001
    /// Advert timestamps: each `WHEN radio advert` is a new advert.
    private var advertClock: UInt32 = RadioTwin.now
    private var receivedLines: [String] = []
    /// Slot and timestamp each channel message was sent with, by text (part of the encrypted packet).
    private var sentChannelMessages: [String: (slot: Int, timestamp: UInt32)] = [:]
    /// Channel slots in use: slot 0 is Public (MyMesh.cpp:1002).
    private var channels: [Int: (name: String, secret: Data)] = [0: ("Public", ChannelCrypto.publicKey)]
    static let maxChannels: UInt8 = 40
    /// The last trace (ping) the app sent: its tag and path.
    private var lastTrace: (tag: UInt32, flags: UInt8, path: Data)?
    private var settings = SettingsSetup()
    private var txPower: Int8 = 10
    private var manualAdd: UInt8 = 0
    private var autoAdd: (config: UInt8, maxHops: UInt8) = (0, 0)
    private var pathHashMode: UInt8 = 0
    /// Packet counters since boot (GET_STATS packets): every packet heard adds one received.
    private var packetCounters = PacketCounters(received: 0, errors: 0)
    /// Airtime counters since boot, seconds (GET_STATS radio).
    private var airtime = Airtime(tx: 0, rx: 0)
    /// Group text payloads already heard: the radio delivers each only once (Mesh.cpp:141).
    private var seenGroupTexts: Set<Data> = []
    /// The timeout the radio gives with each direct message it sends (`send timeout=`; firmware MyMesh.cpp:875-883).
    private var sendTimeoutMilliseconds: UInt32 = 5000
    /// Timestamp of my last flood advert: every copy of it carries the same advert (same payload).
    private var myFloodAdvertTimestamp: UInt32?
    /// Tag of the last discovery request received from the app.
    private var discoveryTag: UInt32?

    /// Fixed time for fictional timestamps (2026-01-01T00:00:00Z).
    public static let now: UInt32 = 1_767_225_600

    public init(clock: TestClock) { self.clock = clock }

    public var deviceName: String { lock.withLock { device.name } }

    /// Counts a connection attempt; false for the first reconnection under `fails the first reconnection`.
    public func acceptsConnection() -> Bool {
        lock.withLock {
            connections += 1
            if failsFirstReconnection, connections == 2 { return false }
            return true
        }
    }

    public enum LinkDrop { case none, afterWrite, duringWrite }

    /// For the first message sent after `drops the link after/during the next message`: when the link drops.
    public func linkDrop(for frame: Data) -> LinkDrop {
        guard let command = try? FrameCodec.decodeCommand(frame) else { return .none }
        switch command {
        case .sendText, .sendChannelText:
            return lock.withLock {
                defer { dropsLinkAfterNextMessage = false; dropsLinkDuringNextMessage = false }
                return dropsLinkDuringNextMessage ? .duringWrite : dropsLinkAfterNextMessage ? .afterWrite : .none
            }
        default: return .none
        }
    }

    public var isVisible: Bool {
        get { lock.withLock { visible } }
        set { lock.withLock { visible = newValue } }
    }

    /// Commands received since the last `clearReceived()`, with semantic names.
    public var received: [String] { lock.withLock { receivedLines } }

    public func clearReceived() { lock.withLock { receivedLines.removeAll() } }

    public func load(_ setup: RadioSetup) {
        lock.withLock {
            if let d = setup.device {
                device = d
                deviceKey = Self.key(prefixHex: d.key, name: d.name)
            }
            let now = clock.seconds
            contacts = setup.contacts.map {
                TwinContact(
                    name: $0.name, type: $0.type, publicKey: Self.key(prefixHex: $0.key ?? "", name: $0.name),
                    routeHops: $0.path, latitude: $0.latitude, longitude: $0.longitude,
                    lastModified: now - UInt32($0.heardSecondsAgo ?? 0))
            }
            // Route IDs once every contact has its key (the route may name other contacts).
            for (index, setup) in setup.contacts.enumerated() where !setup.via.isEmpty {
                contacts[index].routePath = pathIDs(setup.via, size: setup.idSize)
                contacts[index].routeIDSize = setup.idSize
            }
            airtime = setup.airtime ?? Airtime(tx: 0, rx: 0)
            packetCounters = setup.packets ?? PacketCounters(received: 0, errors: 0)
            settings = setup.settings ?? SettingsSetup()
            (txPower, manualAdd, autoAdd, pathHashMode) = (10, 0, (settings.replaceOldest == true ? 1 : 0, 0), 0)
            channels = [0: ("Public", ChannelCrypto.publicKey)]
            for channel in setup.channels {
                channels[channel.slot] = (channel.name, channel.key.flatMap { Data(hex: $0) } ?? Self.channelSecret(channel.name))
            }
            dropsLinkAfterNextMessage = setup.dropsLinkAfterNextMessage
            dropsLinkDuringNextMessage = setup.dropsLinkDuringNextMessage
            failsFirstReconnection = setup.failsFirstReconnection
            sendTimeoutMilliseconds = UInt32(setup.sendTimeoutSeconds ?? 5) * 1000
            setupStatsFault = setup.missesNextStatsRequest ? .miss : setup.answersNextStatsRequestLate ? .late : .none
            queuedMessages = setup.queuedChannelMessages.map { channelMessageFrame(from: $0.from, text: $0.text) }
        }
    }

    // MARK: Commands from the app

    /// Answers one command frame, like the firmware's `handleCmdFrame`.
    public func receive(_ frame: Data) -> [Data] {
        lock.withLock {
            guard let command = try? FrameCodec.decodeCommand(frame) else {
                receivedLines.append("unknown  \(frame.hexString)")
                return [encode(.response(.error(code: 1)))]  // ERR_CODE_UNSUPPORTED_CMD
            }
            // Older firmware does not know newer commands (MyMesh.cpp: ERR_CODE_UNSUPPORTED_CMD).
            if Self.requiredVersion(command) > firmwareVersion {
                receivedLines.append(describe(command) + "  (unsupported)")
                return [encode(.response(.error(code: 1)))]
            }
            receivedLines.append(describe(command))
            var replies = reply(to: command).map(encode)
            if case .getStats = command, statsFault != .none {
                if statsFault == .late { lateReply = replies }
                statsFault = .none
                replies = []
            } else if !lateReply.isEmpty {
                replies = lateReply + replies
                lateReply = []
            }
            return replies
        }
    }

    /// The GIVEN steps are done: faults meant for "the next" request apply from now on.
    public func startFaults() {
        lock.withLock { statsFault = setupStatsFault }
    }

    private func reply(to command: Command) -> [RadioFrame] {
        switch command {
        case .appStart:
            return [.response(.selfInfo(SelfInfo(
                advertType: .chat, txPower: UInt8(bitPattern: txPower), maxTxPower: 22, publicKey: deviceKey,
                latitude: Int32(((device.latitude ?? 0) * 1e6).rounded()), longitude: Int32(((device.longitude ?? 0) * 1e6).rounded()),
                multiAcks: 0, advertLocationPolicy: settings.shareLocation == true ? 1 : 0, telemetryModes: 0, manualAddContacts: manualAdd,
                frequencyKHz: UInt32(((device.frequencyMHz ?? 869.618) * 1000).rounded()), bandwidthHz: 62_500, spreadingFactor: 8, codingRate: 8, name: device.name)))]
        case .deviceQuery:
            return [.response(.deviceInfo(DeviceInfoFrame(
                firmwareVersion: UInt8(firmwareVersion), maxContactsHalf: UInt8((settings.maxContacts ?? 350) / 2), maxChannels: maxChannels, blePin: 123_456,
                buildDate: "15-Oct-2026", model: device.model ?? "RadioTwin", version: "v1.18.0", clientRepeat: firmwareVersion >= 9 ? 0 : nil, pathHashMode: firmwareVersion >= 10 ? pathHashMode : nil)))]
        case .getContacts(let since):
            let selected = contacts.filter { $0.lastModified > (since ?? 0) }
            let newest = contacts.map(\.lastModified).max() ?? (since ?? 0)
            return [.response(.contactsStart(total: UInt32(contacts.count)))]
                + selected.map { .response(.contact(frame(for: $0))) }
                + [.response(.endOfContacts(mostRecentLastModified: newest))]
        case .syncNextMessage:
            guard !queuedMessages.isEmpty else { return [.response(.noMoreMessages)] }
            return [try! FrameCodec.decodeRadioFrame(queuedMessages.removeFirst())]
        case .sendText(_, let attempt, let timestamp, let prefix, let text):
            guard contacts.contains(where: { $0.publicKey.prefix(6) == prefix }) else {
                return [.response(.error(code: 2))]  // ERR_CODE_NOT_FOUND
            }
            let ack = nextAck
            nextAck += 1
            if attempt == 0 { acks[text] = []; firstSendTimestamps[text] = timestamp }
            acks[text, default: []].append(ack)
            return [.response(.sent(flood: false, expectedAck: ack, timeoutMilliseconds: sendTimeoutMilliseconds))]
        case .sendChannelText(let slot, let timestamp, let text):
            sentChannelMessages[text] = (Int(slot), timestamp)
            return [.response(.ok(value: nil))]
        case .sendSelfAdvert(let mode):
            if mode == .flood {
                advertClock += 1
                myFloodAdvertTimestamp = advertClock
            }
            return [.response(.ok(value: nil))]
        case .getChannel(let index):
            // Out of range: ERR_CODE_NOT_FOUND; empty slot: empty name and key (MyMesh.cpp:1752-1764).
            guard index < maxChannels else { return [.response(.error(code: 2))] }
            let slot = channels[Int(index)] ?? ("", Data(repeating: 0, count: 16))
            return [.response(.channelInfo(index: index, name: slot.name, secret: slot.secret))]
        case .setChannel(let index, let name, let secret):
            // Saved; out of range: ERR_CODE_NOT_FOUND (MyMesh.cpp:1775-1779, BaseChatMesh.cpp:933-946).
            guard index < maxChannels else { return [.response(.error(code: 2))] }
            channels[Int(index)] = name.isEmpty ? nil : (name, secret)
            return [.response(.ok(value: nil))]
        case .addContact(let key, let advertType, let name):
            // Updates the contact with that key, or adds it: ERR_CODE_TABLE_FULL when full (MyMesh.cpp:1328-1348).
            let type: NodeType = switch advertType { case .repeater: .repeater; case .room: .room; default: .companion }
            if let index = contacts.firstIndex(where: { $0.publicKey == key }) {
                contacts[index].name = name
                contacts[index].type = type
                contacts[index].routeHops = nil
                contacts[index].lastModified = clock.seconds
            } else {
                guard contacts.count < (settings.maxContacts ?? 350) else { return [.response(.error(code: 3))] }
                contacts.append(TwinContact(name: name, type: type, publicKey: key, routeHops: nil,
                                            latitude: nil, longitude: nil, lastModified: clock.seconds))
            }
            return [.response(.ok(value: nil))]
        case .getDeviceTime:
            return [.response(.currentTime(clock.seconds))]
        case .getTuningParams:
            return [.response(.tuningParams(rxDelay: 0, airtimeFactor: settings.airtimeFactor ?? 1.0))]
        case .getAutoAddConfig:
            return [.response(.autoAddConfig(config: autoAdd.config, maxHops: autoAdd.maxHops))]
        case .setTxPower(let dBm):
            guard dBm >= -9, dBm <= 22 else { return [.response(.error(code: 6))] }  // ERR_CODE_ILLEGAL_ARG
            txPower = dBm
            return [.response(.ok(value: nil))]
        case .setTuningParams(_, let af):
            settings.airtimeFactor = af
            return [.response(.ok(value: nil))]
        case .setOtherParams(let manual, _, let location, _):
            manualAdd = manual
            settings.shareLocation = location != 0
            return [.response(.ok(value: nil))]
        case .setAutoAddConfig(let config, let hops):
            autoAdd = (config, min(hops, 64))
            return [.response(.ok(value: nil))]
        case .setPathHashMode(let mode):
            guard mode < 3 else { return [.response(.error(code: 6))] }
            pathHashMode = mode
            return [.response(.ok(value: nil))]
        case .getDefaultFloodScope:
            guard let region = settings.region else { return [.response(.defaultFloodScope(name: nil, key: nil))] }
            return [.response(.defaultFloodScope(name: region, key: RegionScope.key(region)))]
        case .setFloodScope(let key):
            // In memory only, like the firmware's send_scope (MyMesh.cpp:1978-1985).
            floodScopeOverride = key
            return [.response(.ok(value: nil))]
        case .setDefaultFloodScope(let name, _):
            if let name, name.isEmpty || name.count >= 31 { return [.response(.error(code: 6))] }
            settings.region = name
            return [.response(.ok(value: nil))]
        case .getBattAndStorage:
            return [.response(.battAndStorage(batteryMillivolts: 4100, storageUsedKB: 120, storageTotalKB: 1024))]
        case .sendTracePath(let tag, _, let flags, let path):
            lastTrace = (tag, flags, path)
            return [.response(.sent(flood: false, expectedAck: tag, timeoutMilliseconds: 5000))]
        case .getStats(let type):
            if type == 2 {
                let received = UInt32(packetCounters.received)
                return [.response(.statsPackets(PacketStats(
                    received: received, sent: 0, sentFlood: 0, sentDirect: 0, receivedFlood: received, receivedDirect: 0,
                    receiveErrors: UInt32(packetCounters.errors))))]
            }
            guard type == 1 else { return [.response(.error(code: 1))] }
            return [.response(.statsRadio(
                noiseFloor: Int16(airtime.noise ?? -118), lastRSSI: -95, lastSNR: 0, txAirSeconds: UInt32(airtime.tx), rxAirSeconds: UInt32(airtime.rx)))]
        case .sendControlData(let payload):
            // Sent zero-hop, then OK (MyMesh.cpp:2015-2021).
            if payload.count >= 6, payload[payload.startIndex] & 0xF0 == 0x80 {
                discoveryTag = payload.dropFirst(2).prefix(4).enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) }
            }
            return [.response(.ok(value: nil))]
        }
    }

    // MARK: Events from the mesh (`WHEN radio …`)

    /// Pushes the radio sends to the app for a mesh event. Visibility and link loss are handled by MockTransport.
    public func apply(_ event: RadioEvent) -> [Data] {
        lock.withLock {
            let frames = applyLocked(event)
            // Every packet the radio hears (logged as LOG_RX_DATA) counts as received.
            packetCounters.received += frames.filter { $0.first == 0x88 }.count
            return frames
        }
    }

    private func applyLocked(_ event: RadioEvent) -> [Data] {
        do {
            switch event {
            case .visible, .disconnects, .dropsLink:
                return []
            case .removesContact(let name):
                contacts.removeAll { $0.name == name }
                return []
            case .advert(let advert):
                // The firmware logs the raw packet first (Dispatcher.cpp:199), then pushes the advert.
                let key = contacts.first { $0.name == advert.name }?.publicKey
                    ?? Self.key(prefixHex: "", name: advert.name)
                let rxLog = encode(.push(.rxLog(snr: advert.snr ?? 0, rssi: -90, raw: advertPacket(key: key, hops: advert.path, via: advert.via))))
                if let index = contacts.firstIndex(where: { $0.name == advert.name }) {
                    contacts[index].lastModified = clock.seconds  // BaseChatMesh.cpp:198
                    return [rxLog, encode(.push(.advert(publicKey: contacts[index].publicKey)))]
                }
                let contact = TwinContact(
                    name: advert.name, type: advert.type, publicKey: key,
                    routeHops: nil, latitude: advert.latitude, longitude: advert.longitude, lastModified: clock.seconds)
                contacts.append(contact)
                return [rxLog, encode(.push(.newAdvert(frame(for: contact))))]
            case .message(let from, let text, let hops, _, let snr, let via):
                guard let contact = contacts.first(where: { $0.name == from }) else { return [] }
                // Heard by flood first: the radio logs the packet before it decrypts it (MyMesh.cpp logRxRaw).
                let heard = via.isEmpty ? [] : [encode(.push(.rxLog(
                    snr: snr ?? 0, rssi: -100, raw: directTextPacket(from: contact.publicKey, via: via))))]
                // path_len: hops if it came by flood, 0xFF over a known route (MyMesh.cpp:452).
                let path = hops.map { PathLength(hops: $0, hashSize: 1) } ?? .unknown
                queuedMessages.append(encode(.response(.contactMessage(ContactMessage(
                    snr: snr ?? 0, senderPrefix: contact.publicKey.prefix(6), pathLength: path, textType: .plain,
                    timestamp: clock.seconds, text: text)))))
                return heard + [encode(.push(.messageWaiting))]
            case .airtime(let counters):
                airtime = Airtime(tx: counters.tx, rx: counters.rx, noise: counters.noise ?? airtime.noise)
                return []
            case .packets(let counters):
                packetCounters = counters
                return []
            case .pingAnswer(let snrs):
                // One SNR per hop (path bytes >> flags & 3), plus my radio's own (MyMesh.cpp onTraceRecv).
                guard let trace = lastTrace, snrs.count == (trace.path.count >> Int(trace.flags & 0x03)) + 1 else { return [] }
                return [encode(.push(.traceData(TraceData(
                    tag: trace.tag, auth: 0, flags: trace.flags, path: trace.path, snrs: Array(snrs.dropLast()), finalSNR: snrs.last!))))]
            case .hearsPing(let snrs, let mine):
                // A trace passed on by a repeater: its SNRs so far in the path, the route after the payload header
                // (Mesh.cpp:59-60, sendDirect); logged like every packet heard (Dispatcher.cpp:199).
                guard let trace = lastTrace else { return [] }
                var payload = Data()
                withUnsafeBytes(of: (mine ? trace.tag : trace.tag &+ 1).littleEndian) { payload.append(contentsOf: $0) }
                payload.append(contentsOf: [0, 0, 0, 0, trace.flags])
                payload.append(trace.path)
                let packet = FrameCodec.encode(MeshPacket(
                    routeType: .direct, payloadType: 0x09, pathLength: PathLength(hops: snrs.count, hashSize: 1),
                    path: Data(snrs.map { UInt8(bitPattern: Int8(($0 * 4).rounded())) }), payload: payload))
                return [encode(.push(.rxLog(snr: 3.0, rssi: -100, raw: packet)))]
            case .discoveryAnswer(let from, let heardMe, let snr, let mine):
                // Answers to anyone's request reach the app; only mine carry my tag.
                guard let myTag = discoveryTag else { return [] }
                let key = contacts.first { $0.name == from }?.publicKey ?? Self.key(prefixHex: "", name: from)
                let answer = Discovery.Answer(
                    nodeType: 2, heardMe: heardMe, tag: mine ? myTag : myTag &+ 1, publicKey: key)
                return [encode(.push(.controlData(
                    snr: snr, rssi: -100, pathLength: PathLength(hops: 0, hashSize: 1), payload: Discovery.answerPayload(answer))))]
            case .hearsPacket(let snr, let toMe):
                return [encode(.push(.rxLog(snr: snr, rssi: -110, raw: relayedTextPacket(toMe: toMe))))]
            case .hearsMyAdvert(let via):
                // A copy of my own flood advert: logged, then dropped as already sent (Mesh.cpp:651).
                guard let timestamp = myFloodAdvertTimestamp else { return [] }
                let payload = FrameCodec.encode(AdvertPayload(
                    publicKey: deviceKey, timestamp: timestamp, signature: Data(repeating: 0x5e, count: 64), appData: Data()))
                let packet = FrameCodec.encode(MeshPacket(
                    routeType: .flood, payloadType: MeshPacket.payloadTypeAdvert,
                    pathLength: PathLength(hops: via.count, hashSize: 1), path: pathIDs(via), payload: payload))
                return [encode(.push(.rxLog(snr: 2.0, rssi: -100, raw: packet)))]
            case .hearsMyMessage(let text, let via):
                // Logged, then dropped as already sent (Mesh.cpp:651): no message for the app.
                guard let sent = sentChannelMessages[text], let channel = channels[sent.slot] else { return [] }
                let payload = ChannelCrypto.encrypt(
                    secret: channel.secret, timestamp: sent.timestamp, text: "\(device.name): \(text)")
                return [encode(.push(.rxLog(snr: 2.0, rssi: -100, raw: groupTextPacket(payload, via: via))))]
            case .hearsPublicMessage(let from, let text, let via, let snr, let channelName, let scoped, let region, let idSize):
                // Logged (Dispatcher.cpp:199); then, if the radio has the channel and has not seen it yet,
                // decrypted and queued for the app (Mesh.cpp:141, MyMesh.cpp:548-565).
                let slot = channelName.map { name in channels.first { $0.value.name == name }?.key } ?? 0
                let secret = slot.flatMap { channels[$0]?.secret } ?? Self.channelSecret(channelName ?? "")
                let payload = ChannelCrypto.encrypt(secret: secret, timestamp: clock.seconds, text: "\(from): \(text)")
                let rxLog = encode(.push(.rxLog(snr: snr ?? 2.0, rssi: -100, raw: groupTextPacket(payload, via: via, scoped: scoped, region: region, idSize: idSize))))
                guard let slot, seenGroupTexts.insert(payload).inserted else { return [rxLog] }
                queuedMessages.append(channelMessageFrame(
                    from: from, text: text, slot: UInt8(slot), hops: via.count, snr: snr ?? 2.0))
                return [rxLog, encode(.push(.messageWaiting))]
            case .channelMessage(let from, let text, let channel):
                let slot = channel.flatMap { name in channels.first { $0.value.name == name }?.key } ?? 0
                queuedMessages.append(channelMessageFrame(from: from, text: text, slot: UInt8(slot)))
                return [encode(.push(.messageWaiting))]
            case .replacesChannel(let slot, let name):
                // Another app's SET_CHANNEL (MyMesh.cpp:1769-1780): saved, nothing pushed to this app.
                channels[slot] = (name, Self.channelSecret(name))
                return []
            case .deliveryAck(let text, let attempt):
                guard let sent = acks[text] else { return [] }
                let index = attempt.map { $0 - 1 } ?? sent.count - 1
                guard sent.indices.contains(index) else { return [] }
                let ack = sent[index]
                return [encode(.push(.sendConfirmed(ack: ack, roundTripMilliseconds: 1500)))]
            case .pathLearned(let name, let path):
                guard let index = contacts.firstIndex(where: { $0.name == name }) else { return [] }
                contacts[index].routeHops = path
                contacts[index].lastModified = clock.seconds  // BaseChatMesh.cpp:357
                return [encode(.push(.pathUpdated(publicKey: contacts[index].publicKey)))]
            case .replacesContact(let name):
                // allocateContactSlot (BaseChatMesh.cpp:91-103) -> onContactOverwrite (MyMesh.cpp:343-350).
                guard let index = contacts.firstIndex(where: { $0.name == name }) else { return [] }
                let key = contacts.remove(at: index).publicKey
                return [encode(.push(.contactDeleted(publicKey: key)))]
            case .reportsContactsFull:
                return [encode(.push(.contactsFull))]  // onContactsFull, MyMesh.cpp:352-357
            }
        }
    }

    // MARK: Helpers

    /// Public channel message as queued by the firmware: text is "<sender>: <message>".
    private func channelMessageFrame(from: String, text: String, slot: UInt8 = 0, hops: Int = 1, snr: Double = 0) -> Data {
        encode(.response(.channelMessage(ChannelMessage(
            snr: snr, channel: slot, pathLength: PathLength(hops: hops, hashSize: 1), textType: .plain,
            timestamp: clock.seconds, text: "\(from): \(text)"))))
    }

    private func frame(for c: TwinContact) -> ContactFrame {
        let path = c.routeHops.map { PathLength(hops: $0, hashSize: c.routeIDSize) } ?? .unknown
        return ContactFrame(
            publicKey: c.publicKey, type: Self.advertType(c.type), flags: 0, outPathLength: path,
            outPath: c.routePath ?? Data(repeating: 0x11, count: path.byteCount), name: c.name, lastAdvertTimestamp: Self.now,
            latitude: Int32((c.latitude ?? 0) * 1e6), longitude: Int32((c.longitude ?? 0) * 1e6),
            lastModified: c.lastModified)
    }

    /// An advert as received over the air: zero hop = direct route with empty path (Mesh.cpp:717-721),
    /// otherwise flood with one 1-byte hash per hop. Signature and app data are fictional.
    private func advertPacket(key: Data, hops: Int, via: [String] = []) -> Data {
        advertClock += 1
        let payload = FrameCodec.encode(AdvertPayload(
            publicKey: key, timestamp: advertClock, signature: Data(repeating: 0x5e, count: 64), appData: Data()))
        return FrameCodec.encode(MeshPacket(
            routeType: hops == 0 ? .direct : .flood, payloadType: MeshPacket.payloadTypeAdvert,
            pathLength: PathLength(hops: hops, hashSize: 1),
            path: via.isEmpty ? Data(repeating: 0x22, count: hops) : pathIDs(via), payload: payload))
    }

    /// First key byte of each named node (contact key, or the fictional key of an unknown name).
    /// Each repeater's ID: the first `size` bytes of its key (Packet.h path hashes).
    private func pathIDs(_ names: [String], size: Int = 1) -> Data {
        names.reduce(Data()) { ids, name in
            ids + (contacts.first { $0.name == name }?.publicKey ?? Self.key(prefixHex: "", name: name)).prefix(size)
        }
    }

    /// A direct text message between two other nodes, relayed by flood one hop (Packet.h:21: dest hash,
    /// src hash, MAC, ciphertext). All bytes fictional.
    private func relayedTextPacket(toMe: Bool = false) -> Data {
        FrameCodec.encode(MeshPacket(
            routeType: .flood, payloadType: 0x02, pathLength: PathLength(hops: 1, hashSize: 1),
            path: Data([0x33]), payload: Data([toMe ? deviceKey[0] : 0x44, 0x55, 0xa1, 0xa2]) + Data(repeating: 0x77, count: 16)))
    }

    /// A direct text message to me, passed on by flood through `via` in order (Mesh.cpp:488-510: dest hash = my key's
    /// first byte, src hash = the sender's, MAC, ciphertext). Ciphertext and MAC fictional.
    private func directTextPacket(from sender: Data, via: [String]) -> Data {
        FrameCodec.encode(MeshPacket(
            routeType: .flood, payloadType: 0x02, pathLength: PathLength(hops: via.count, hashSize: 1),
            path: pathIDs(via, size: 1), payload: Data([deviceKey[0], sender[0], 0xa1, 0xa2]) + Data(repeating: 0x77, count: 16)))
    }

    /// A group text passed on by `via`, in order: each repeater appends the first byte of its key (Mesh.cpp:349).
    /// Region-scoped packets carry two transport codes (Packet.h:14; fictional values).
    private func groupTextPacket(_ payload: Data, via: [String], scoped: Bool = false, region: String? = nil, idSize: Int = 1) -> Data {
        // A region's real code (TransportKeyStore.cpp:4-18), or a fictional one for `scoped=yes`.
        let codes: [UInt16]? = region.map { [RegionScope.code(key: RegionScope.key($0), payloadType: 0x05, payload: payload), 0] }
            ?? (scoped ? [0x1234, 0] : nil)
        return FrameCodec.encode(MeshPacket(
            routeType: codes != nil ? .transportFlood : .flood, payloadType: 0x05, transportCodes: codes,
            pathLength: PathLength(hops: via.count, hashSize: idSize), path: pathIDs(via, size: idSize), payload: payload))
    }

    private func describe(_ command: Command) -> String {
        switch command {
        case .appStart: return "app_start"
        case .deviceQuery: return "device_query"
        case .getContacts: return "get_contacts"
        case .syncNextMessage: return "sync_next_message"
        case .sendText(_, let attempt, let timestamp, let prefix, let text):
            let name = contacts.first { $0.publicKey.prefix(6) == prefix }?.name
                ?? prefix.hexString
            guard attempt > 0 else { return "send_text  to=\(name)  \"\(text)\"" }
            let same = firstSendTimestamps[text] == timestamp ? "same timestamp" : "new timestamp"
            return "send_text  to=\(name)  \"\(text)\"  attempt=\(attempt)  \(same)"
        case .sendChannelText(let channel, _, let text):
            return "send_channel  channel=\(channel == 0 ? "public" : String(channel))  \"\(text)\""
        case .sendSelfAdvert(let mode):
            return "send_advert  \(mode == .flood ? "flood" : "zero-hop")"
        case .getChannel(let index):
            return "get_channel  index=\(index)"
        case .setChannel(let index, let name, let secret):
            return "set_channel  index=\(index)  name=\"\(name)\"  secret=\(secret.hexString)"
        case .addContact(let key, let type, let name):
            return "add_contact  key=\(key.hexString)  type=\(type == .repeater ? "repeater" : type == .room ? "room" : type == .sensor ? "sensor" : "companion")  name=\"\(name)\"  path=unknown"
        case .getDeviceTime:
            return "get_device_time"
        case .getTuningParams: return "get_tuning_params"
        case .setTxPower(let dBm): return "set_tx_power  \(dBm) dBm"
        case .setTuningParams(_, let af): return "set_tuning_params  airtime_factor=\(af)"
        case .setOtherParams(let manual, let telemetry, let location, let multiAcks):
            return "set_other_params  manual_add=\(manual)  telemetry=\(String(format: "0x%02x", telemetry))  location=\(location == 0 ? "off" : "on")  multi_acks=\(multiAcks)"
        case .setAutoAddConfig(let config, let hops):
            let kinds = [(1, "companions"), (2, "repeaters"), (3, "rooms"), (4, "sensors")].filter { (config >> $0.0) & 1 == 1 }.map(\.1)
            let all = (config & 1 == 1 ? ["overwrite oldest"] : []) + kinds
            return "set_autoadd_config  \(all.isEmpty ? "no types" : all.joined(separator: ", "))  max_hops=\(hops)"
        case .setDefaultFloodScope(let name, _): return "set_default_flood_scope  \(name ?? "none")"
        case .setFloodScope(let key): return key.map { "set_flood_scope  key=\($0.hexString)" } ?? "set_flood_scope  none"
        case .setPathHashMode(let mode): return "set_path_hash_mode  \(mode + 1) byte\(mode == 0 ? "" : "s")"
        case .getAutoAddConfig: return "get_autoadd_config"
        case .getDefaultFloodScope: return "get_default_flood_scope"
        case .getBattAndStorage: return "get_batt_and_storage"
        case .sendTracePath(_, _, let flags, let path):
            // Read as the repeaters do: IDs of 1 << (flags & 3) bytes (Mesh.cpp:50-56).
            let size = 1 << Int(flags & 0x03)
            let names = stride(from: 0, to: path.count, by: size).map { offset in
                let id = path.dropFirst(offset).prefix(size)
                return contacts.first { $0.publicKey.starts(with: id) }?.name
                    ?? "?" + id.hexString
            }
            return "send_trace  via " + names.joined(separator: ", ") + (size == 1 ? "" : "  \(size)-byte IDs")
        case .getStats(let type):
            return "get_stats  \(type == 1 ? "radio" : type == 2 ? "packets" : String(type))"
        case .sendControlData(let payload):
            return payload.first.map { $0 & 0xF0 == 0x80 } == true && payload.count >= 2 && payload[payload.startIndex + 1] == Discovery.repeaterFilter
                ? "send_control  discover repeaters" : "send_control"
        }
    }

    private func encode(_ frame: RadioFrame) -> Data { FrameCodec.encode(frame) }

    /// Hashtag channels: first 16 bytes of SHA-256 of the name (spec "companion protocol"). Other names get a
    /// fictional private key.
    static func channelSecret(_ name: String) -> Data {
        let seed = name.hasPrefix("#") ? name : "fictional private channel \(name)"
        return Data(SHA256.hash(data: Data(seed.utf8))).prefix(16)
    }

    private var firmwareVersion: Int { device.firmware ?? 14 }
    /// The region override set by SET_FLOOD_SCOPE_KEY (nil = the default region). Lost when the radio restarts.
    public private(set) var floodScopeOverride: Data?
    private var maxChannels: UInt8 { UInt8(settings.maxChannels ?? Int(Self.maxChannels)) }

    /// Protocol version each command first appeared in (companion release history; see Capabilities).
    static func requiredVersion(_ command: Command) -> Int {
        switch command {
        case .getDeviceTime, .sendTracePath, .setTuningParams: 3
        case .setOtherParams: 4
        case .getBattAndStorage: 6
        case .getTuningParams: 7
        case .sendControlData, .getStats, .getAutoAddConfig, .setAutoAddConfig: 8
        case .setPathHashMode: 10
        case .getDefaultFloodScope, .setDefaultFloodScope, .setFloodScope: 11
        default: 1
        }
    }

    static func advertType(_ type: NodeType) -> AdvertType {
        switch type {
        case .companion: .chat
        case .repeater: .repeater
        case .room: .room
        }
    }

    /// Fictional 32-byte key: the given hex prefix, completed with SHA-256 of the name.
    static func key(prefixHex: String, name: String) -> Data {
        var prefix = Data()
        var index = prefixHex.startIndex
        while let next = prefixHex.index(index, offsetBy: 2, limitedBy: prefixHex.endIndex), index < prefixHex.endIndex {
            if let byte = UInt8(prefixHex[index..<next], radix: 16) { prefix.append(byte) }
            index = next
        }
        let hash = Data(SHA256.hash(data: Data(name.utf8)))
        return (prefix + hash).prefix(32)
    }
}
