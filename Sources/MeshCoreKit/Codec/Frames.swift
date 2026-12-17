import Foundation

// Frame types of the MeshCore companion protocol.
// Sources: official spec https://docs.meshcore.io/companion_protocol/ (last updated 2026-03-08) and
// firmware companion-v1.18.0 (commit 81dbae5), examples/companion_radio/MyMesh.cpp ("MyMesh.cpp:<line>").
// Where they disagree, the firmware running on the radio wins; the disagreement is noted.

/// Path length byte (firmware src/Packet.h:79-83): bits 7-6 = hash size - 1, bits 5-0 = hop count.
/// `0xFF` means "no known path" for a contact's out path, and "arrived direct" for a received message.
public struct PathLength: Sendable, Equatable {
    public var raw: UInt8
    public init(raw: UInt8) { self.raw = raw }
    public init(hops: Int, hashSize: Int) { raw = UInt8((hashSize - 1) << 6 | (hops & 63)) }

    public static let unknown = PathLength(raw: 0xFF)
    public var isUnknown: Bool { raw == 0xFF }
    public var hops: Int { Int(raw & 63) }
    public var hashSize: Int { Int(raw >> 6) + 1 }
    /// Bytes of path data that follow on the wire.
    public var byteCount: Int { isUnknown ? 0 : hops * hashSize }
}

/// `ADV_TYPE_*` (firmware src/helpers/AdvertDataHelpers.h:7-11).
public enum AdvertType: Sendable, Equatable {
    case none, chat, repeater, room, sensor
    case other(UInt8)

    public init(raw: UInt8) {
        self = switch raw {
        case 0: .none
        case 1: .chat
        case 2: .repeater
        case 3: .room
        case 4: .sensor
        default: .other(raw)
        }
    }

    public var raw: UInt8 {
        switch self {
        case .none: 0
        case .chat: 1
        case .repeater: 2
        case .room: 3
        case .sensor: 4
        case .other(let raw): raw
        }
    }
}

/// `TXT_TYPE_*` (firmware src/helpers/TxtDataHelpers.h:6-9).
public enum TextType: Sendable, Equatable {
    case plain, cliData, signedPlain, cliCommand
    case other(UInt8)

    public init(raw: UInt8) {
        self = switch raw {
        case 0: .plain
        case 1: .cliData
        case 2: .signedPlain
        case 3: .cliCommand
        default: .other(raw)
        }
    }

    public var raw: UInt8 {
        switch self {
        case .plain: 0
        case .cliData: 1
        case .signedPlain: 2
        case .cliCommand: 3
        case .other(let raw): raw
        }
    }
}

public enum AdvertMode: Sendable, Equatable {
    case zeroHop
    case flood
}

// MARK: - App → radio

public enum Command: Sendable, Equatable {
    /// 0x01. Bytes 1-7 reserved, 8+ app name (spec "APP_START"; firmware requires len >= 8, MyMesh.cpp:1076).
    case appStart(appName: String)
    /// 0x16. Byte 1 = protocol version the app understands (spec "DEVICE_QUERY").
    case deviceQuery(appVersion: UInt8)
    /// 0x04. Optional 4-byte 'since' filter (MyMesh.cpp:1238-1245; not on the spec page).
    case getContacts(since: UInt32?)
    /// 0x0A (spec "GET_MESSAGE / SYNC_NEXT_MESSAGE").
    case syncNextMessage
    /// 0x02 (MyMesh.cpp:1132-1176; not on the spec page). Recipient = first 6 bytes of its public key.
    case sendText(type: TextType, attempt: UInt8, timestamp: UInt32, recipientPrefix: Data, text: String)
    /// 0x03, text type plain (spec "SEND_CHANNEL_MESSAGE"; MyMesh.cpp:1178-1197).
    case sendChannelText(channel: UInt8, timestamp: UInt32, text: String)
    /// 0x07. Byte 1: 1 = flood, 0 or absent = zero hop (MyMesh.cpp:1297-1316; not on the spec page).
    case sendSelfAdvert(AdvertMode)
    /// 0x1F + channel index (spec "GET_CHANNEL"; MyMesh.cpp:1752).
    case getChannel(index: UInt8)
    /// SET_CHANNEL: name (32 bytes) and 128-bit key (MyMesh.cpp:1769-1780).
    case setChannel(index: UInt8, name: String, secret: Data)
    /// 0x09 ADD_UPDATE_CONTACT: key, type, flags, path length, path (64), name (32), last advert, lat, lon
    /// (MyMesh.cpp:196-217, 1328-1348). Sent with no route (0xff, ContactInfo.h:6), last advert 0 and position 0, so a
    /// new contact's position is not left unset. Reply: OK, or ERR table full.
    case addContact(publicKey: Data, type: AdvertType, name: String)
    /// 0x05, no arguments (MyMesh.cpp:1281; not on the spec page). Reply: CURR_TIME.
    case getDeviceTime
    /// 0x24 + tag, auth code, flags (bits 0-1: path hash size code, size = 1 << code), path hashes; sent direct along
    /// the path (MyMesh.cpp:1813-1838; not on the spec page). Reply: SENT with the tag and a timeout.
    case sendTracePath(tag: UInt32, auth: UInt32, flags: UInt8, path: Data)
    /// 0x2B: rx delay and airtime factor (MyMesh.cpp:1481-1487). 0x3B: auto-add rules (MyMesh.cpp:2030-2035).
    /// 0x40: default flood scope (MyMesh.cpp:2006-2014). 0x14: battery and storage (MyMesh.cpp:1517-1527).
    /// None of them is on the spec page.
    case getTuningParams
    /// Setters, each answered with OK (MyMesh.cpp, not on the spec page): 0x0C tx power (int8, 1460-1469);
    /// 0x15 rx delay and airtime factor x1000 (1470-1480); 0x26 manual add, telemetry modes, location policy,
    /// multi acks (1488-1502); 0x3A auto-add bitmask and max hops (2023-2029); 0x3D 0 + path hash mode (1503-1510).
    case setTxPower(dBm: Int8)
    case setTuningParams(rxDelay: Double, airtimeFactor: Double)
    case setOtherParams(manualAdd: UInt8, telemetry: UInt8, advertLocationPolicy: UInt8, multiAcks: UInt8)
    case setAutoAddConfig(config: UInt8, maxHops: UInt8)
    case setPathHashMode(UInt8)
    /// 0x3F + 31-byte name + 16-byte key to set, nothing to clear (MyMesh.cpp:1989-2005).
    case setDefaultFloodScope(name: String?, key: Data?)
    /// The region override for the next flood sends, in memory only (nil = back to the default region).
    case setFloodScope(key: Data?)
    case getAutoAddConfig
    case getDefaultFloodScope
    case getBattAndStorage
    /// 0x38 + stats type (0 core, 1 radio, 2 packets) (MyMesh.cpp:1914; not on the spec page).
    case getStats(type: UInt8)
    /// 0x37 + control payload, sent zero-hop; first payload byte must have bit 7 set (MyMesh.cpp:2015-2021).
    case sendControlData(Data)

    public var name: String {
        switch self {
        case .appStart: "APP_START (0x01)"
        case .deviceQuery: "DEVICE_QUERY (0x16)"
        case .getContacts: "GET_CONTACTS (0x04)"
        case .syncNextMessage: "SYNC_NEXT_MESSAGE (0x0a)"
        case .sendText: "SEND_TXT_MSG (0x02)"
        case .sendChannelText: "SEND_CHANNEL_TXT_MSG (0x03)"
        case .sendSelfAdvert: "SEND_SELF_ADVERT (0x07)"
        case .getChannel: "GET_CHANNEL (0x1f)"
        case .setChannel: "SET_CHANNEL (0x20)"
        case .addContact: "ADD_UPDATE_CONTACT (0x09)"
        case .getDeviceTime: "GET_DEVICE_TIME (0x05)"
        case .sendControlData: "SEND_CONTROL_DATA (0x37)"
        case .getStats: "GET_STATS (0x38)"
        case .sendTracePath: "SEND_TRACE_PATH (0x24)"
        case .getTuningParams: "GET_TUNING_PARAMS (0x2b)"
        case .setTxPower: "SET_RADIO_TX_POWER (0x0c)"
        case .setTuningParams: "SET_TUNING_PARAMS (0x15)"
        case .setOtherParams: "SET_OTHER_PARAMS (0x26)"
        case .setAutoAddConfig: "SET_AUTOADD_CONFIG (0x3a)"
        case .setPathHashMode: "SET_PATH_HASH_MODE (0x3d)"
        case .setDefaultFloodScope: "SET_DEFAULT_FLOOD_SCOPE (0x3f)"
        case .setFloodScope: "SET_FLOOD_SCOPE_KEY (0x36)"
        case .getAutoAddConfig: "GET_AUTOADD_CONFIG (0x3b)"
        case .getDefaultFloodScope: "GET_DEFAULT_FLOOD_SCOPE (0x40)"
        case .getBattAndStorage: "GET_BATT_AND_STORAGE (0x14)"
        }
    }
}

// MARK: - Radio → app

/// RESP_CODE_SELF_INFO, reply to APP_START (spec "SELF_INFO"; MyMesh.cpp:1084-1114).
public struct SelfInfo: Sendable, Equatable {
    public var advertType: AdvertType
    public var txPower: UInt8
    public var maxTxPower: UInt8
    public var publicKey: Data
    /// Microdegrees (degrees × 1e6), signed (MyMesh.cpp: `int32_t lat`).
    public var latitude: Int32
    public var longitude: Int32
    public var multiAcks: UInt8
    public var advertLocationPolicy: UInt8
    /// env bits 5-4, loc bits 3-2, base bits 1-0.
    public var telemetryModes: UInt8
    public var manualAddContacts: UInt8
    /// MHz × 1000.
    public var frequencyKHz: UInt32
    /// kHz × 1000.
    public var bandwidthHz: UInt32
    public var spreadingFactor: UInt8
    public var codingRate: UInt8
    public var name: String

    public init(
        advertType: AdvertType, txPower: UInt8, maxTxPower: UInt8, publicKey: Data,
        latitude: Int32, longitude: Int32, multiAcks: UInt8, advertLocationPolicy: UInt8,
        telemetryModes: UInt8, manualAddContacts: UInt8, frequencyKHz: UInt32, bandwidthHz: UInt32,
        spreadingFactor: UInt8, codingRate: UInt8, name: String
    ) {
        self.advertType = advertType
        self.txPower = txPower
        self.maxTxPower = maxTxPower
        self.publicKey = publicKey
        self.latitude = latitude
        self.longitude = longitude
        self.multiAcks = multiAcks
        self.advertLocationPolicy = advertLocationPolicy
        self.telemetryModes = telemetryModes
        self.manualAddContacts = manualAddContacts
        self.frequencyKHz = frequencyKHz
        self.bandwidthHz = bandwidthHz
        self.spreadingFactor = spreadingFactor
        self.codingRate = codingRate
        self.name = name
    }
}

/// RESP_CODE_DEVICE_INFO, reply to DEVICE_QUERY (spec "DEVICE_INFO", fw >= 3 layout; MyMesh.cpp:1056-1075).
public struct DeviceInfoFrame: Sendable, Equatable {
    public var firmwareVersion: UInt8
    /// Raw byte; the real maximum is twice this value.
    public var maxContactsHalf: UInt8
    public var maxChannels: UInt8
    public var blePin: UInt32
    public var buildDate: String
    public var model: String
    public var version: String
    /// fw v9+.
    public var clientRepeat: UInt8?
    /// fw v10+.
    public var pathHashMode: UInt8?

    public var maxContacts: Int { Int(maxContactsHalf) * 2 }

    public init(
        firmwareVersion: UInt8, maxContactsHalf: UInt8, maxChannels: UInt8, blePin: UInt32,
        buildDate: String, model: String, version: String, clientRepeat: UInt8?, pathHashMode: UInt8?
    ) {
        self.firmwareVersion = firmwareVersion
        self.maxContactsHalf = maxContactsHalf
        self.maxChannels = maxChannels
        self.blePin = blePin
        self.buildDate = buildDate
        self.model = model
        self.version = version
        self.clientRepeat = clientRepeat
        self.pathHashMode = pathHashMode
    }
}

/// RESP_CODE_CONTACT and PUSH_CODE_NEW_ADVERT body (`writeContactRespFrame`, MyMesh.cpp:171-192).
/// 148 bytes including the code byte.
public struct ContactFrame: Sendable, Equatable {
    public var publicKey: Data
    public var type: AdvertType
    public var flags: UInt8
    public var outPathLength: PathLength
    /// Only the bytes in use (`outPathLength.byteCount`); the 64-byte field is zero padded on encode.
    public var outPath: Data
    public var name: String
    public var lastAdvertTimestamp: UInt32
    /// Microdegrees.
    public var latitude: Int32
    public var longitude: Int32
    public var lastModified: UInt32

    public init(
        publicKey: Data, type: AdvertType, flags: UInt8, outPathLength: PathLength, outPath: Data,
        name: String, lastAdvertTimestamp: UInt32, latitude: Int32, longitude: Int32, lastModified: UInt32
    ) {
        self.publicKey = publicKey
        self.type = type
        self.flags = flags
        self.outPathLength = outPathLength
        self.outPath = outPath
        self.name = name
        self.lastAdvertTimestamp = lastAdvertTimestamp
        self.latitude = latitude
        self.longitude = longitude
        self.lastModified = lastModified
    }
}

/// RESP_CODE_CONTACT_MSG_RECV (0x07) and _V3 (0x10) (spec; `queueMessage`, MyMesh.cpp:440-470).
public struct ContactMessage: Sendable, Equatable {
    /// V3 only: SNR in dB (int8 / 4).
    public var snr: Double?
    public var senderPrefix: Data
    /// `0xFF` = arrived direct, otherwise the flood path length.
    public var pathLength: PathLength
    public var textType: TextType
    public var timestamp: UInt32
    /// Only for `signedPlain`: 4 extra bytes (spec "signature"; firmware passes `sender_prefix`).
    public var signedExtra: Data?
    public var text: String

    public init(
        snr: Double?, senderPrefix: Data, pathLength: PathLength, textType: TextType,
        timestamp: UInt32, signedExtra: Data? = nil, text: String
    ) {
        self.snr = snr
        self.senderPrefix = senderPrefix
        self.pathLength = pathLength
        self.textType = textType
        self.timestamp = timestamp
        self.signedExtra = signedExtra
        self.text = text
    }
}

/// RESP_CODE_CHANNEL_MSG_RECV (0x08) and _V3 (0x11) (spec; MyMesh.cpp:558-585).
/// The text is `"<sender>: <message>"` (src/helpers/BaseChatMesh.cpp:523).
public struct ChannelMessage: Sendable, Equatable {
    public var snr: Double?
    public var channel: UInt8
    public var pathLength: PathLength
    public var textType: TextType
    public var timestamp: UInt32
    public var text: String

    public init(snr: Double?, channel: UInt8, pathLength: PathLength, textType: TextType, timestamp: UInt32, text: String) {
        self.snr = snr
        self.channel = channel
        self.pathLength = pathLength
        self.textType = textType
        self.timestamp = timestamp
        self.text = text
    }
}

public enum Response: Sendable, Equatable {
    /// 0x00. Firmware sends 1 byte (MyMesh.cpp:153); spec allows an optional uint32.
    case ok(value: UInt32?)
    /// 0x01 + error code (MyMesh.cpp:158).
    case error(code: UInt8?)
    case selfInfo(SelfInfo)
    case deviceInfo(DeviceInfoFrame)
    /// 0x02 + total contacts (MyMesh.cpp:1247-1251).
    case contactsStart(total: UInt32)
    case contact(ContactFrame)
    /// 0x04 + most recent lastmod (MyMesh.cpp:2404-2407).
    case endOfContacts(mostRecentLastModified: UInt32)
    /// 0x06, reply to SEND_TXT_MSG (MyMesh.cpp:1165-1169). Note: SEND_CHANNEL_TXT_MSG gets OK, not SENT,
    /// in this firmware (MyMesh.cpp:1192), unlike the spec page.
    case sent(flood: Bool, expectedAck: UInt32, timeoutMilliseconds: UInt32)
    case contactMessage(ContactMessage)
    case channelMessage(ChannelMessage)
    /// 0x0A (MyMesh.cpp:1421).
    case noMoreMessages
    /// 0x12: index, 32-byte name, 16-byte secret (spec "CHANNEL_INFO"; MyMesh.cpp:1756-1763).
    /// The secret is the channel key: never print or store it.
    case channelInfo(index: UInt8, name: String, secret: Data)
    /// 0x18, type 1 (radio): noise floor (int16 dBm), last RSSI (int8), last SNR (int8 / 4), transmit and receive
    /// airtime since boot in seconds (u32 each) (MyMesh.cpp:1929-1943; not on the spec page).
    case statsRadio(noiseFloor: Int16, lastRSSI: Int8, lastSNR: Double, txAirSeconds: UInt32, rxAirSeconds: UInt32)
    /// 0x18, type 2 (packets): received, sent, sent flood, sent direct, received flood, received direct, receive
    /// errors, u32 each (MyMesh.cpp:1943-1961; not on the spec page).
    case statsPackets(PacketStats)
    /// 0x17: rx delay base and airtime factor, each x1000 as u32.
    case tuningParams(rxDelay: Double, airtimeFactor: Double)
    /// 0x19: auto-add bitmask (bit 0 overwrite oldest, 1 companions, 2 repeaters, 3 rooms, 4 sensors) and max hops
    /// (0 = no limit) (MyMesh.cpp:147-151; NodePrefs.h:38, 44).
    case autoAddConfig(config: UInt8, maxHops: UInt8)
    /// 0x1C, then 31-byte name and 16-byte key when a scope is set; nothing more when none.
    case defaultFloodScope(name: String?, key: Data?)
    /// 0x0C: battery mV (u16), storage used and total in kB (u32 each).
    case battAndStorage(batteryMillivolts: UInt16, storageUsedKB: UInt32, storageTotalKB: UInt32)
    /// 0x09 + the radio's clock, seconds since 1970 (spec "PACKET_CURRENT_TIME", no layout; MyMesh.cpp:1283-1286).
    case currentTime(UInt32)
}

public enum Push: Sendable, Equatable {
    /// 0x80 + 32-byte public key: advert from a contact already known (MyMesh.cpp:363-365).
    case advert(publicKey: Data)
    /// 0x81 + 32-byte public key (MyMesh.cpp:409-412).
    case pathUpdated(publicKey: Data)
    /// 0x8F + 32-byte public key: the list was full and the radio replaced this contact (MyMesh.cpp:343-350).
    case contactDeleted(publicKey: Data)
    /// 0x90, no payload: the list is full and the new node was not added (MyMesh.cpp:352-357).
    case contactsFull
    /// 0x82 + 4-byte ack + 4-byte round trip ms (MyMesh.cpp:426-430). The spec page shows a
    /// 6-byte "PACKET_ACK" instead; the firmware on the radio sends this layout.
    case sendConfirmed(ack: UInt32, roundTripMilliseconds: UInt32)
    /// 0x83, no payload: call SYNC_NEXT_MESSAGE (MyMesh.cpp:471).
    case messageWaiting
    /// 0x88 + SNR (int8 / 4) + RSSI (int8) + raw received packet (`logRxRaw`, MyMesh.cpp:291-302).
    case rxLog(snr: Double, rssi: Int8, raw: Data)
    /// 0x8A + contact layout: advert from a node not yet in contacts (MyMesh.cpp:361).
    case newAdvert(ContactFrame)
    /// 0x89 + 0, path length, flags, tag, auth, path hashes, one SNR per hop (int8 / 4), final SNR
    /// (MyMesh.cpp:855-879; not on the spec page).
    case traceData(TraceData)
    /// 0x8E + SNR (int8 / 4) + RSSI (int8) + path_len + control payload (MyMesh.cpp:810-827).
    case controlData(snr: Double, rssi: Int8, pathLength: PathLength, payload: Data)
}

/// A trace that came back: the path it followed and the SNR at each hop.
public struct TraceData: Sendable, Equatable {
    public var tag: UInt32
    public var auth: UInt32
    public var flags: UInt8
    /// Path hashes, `hashSize` bytes each.
    public var path: Data
    /// SNR at which each hop heard it, dB.
    public var snrs: [Double]
    /// SNR at which my radio heard the last hop, dB.
    public var finalSNR: Double
    public var hashSize: Int { 1 << Int(flags & 0x03) }

    public init(tag: UInt32, auth: UInt32, flags: UInt8, path: Data, snrs: [Double], finalSNR: Double) {
        self.tag = tag
        self.auth = auth
        self.flags = flags
        self.path = path
        self.snrs = snrs
        self.finalSNR = finalSNR
    }
}

public struct PacketStats: Sendable, Equatable {
    public var received, sent, sentFlood, sentDirect, receivedFlood, receivedDirect, receiveErrors: UInt32
    public init(received: UInt32, sent: UInt32, sentFlood: UInt32, sentDirect: UInt32, receivedFlood: UInt32,
                receivedDirect: UInt32, receiveErrors: UInt32) {
        self.received = received
        self.sent = sent
        self.sentFlood = sentFlood
        self.sentDirect = sentDirect
        self.receivedFlood = receivedFlood
        self.receivedDirect = receivedDirect
        self.receiveErrors = receiveErrors
    }
}

/// Node discovery control payloads (simple_repeater MyMesh.cpp:786-817).
public enum Discovery {
    /// `1 << ADV_TYPE_REPEATER` (AdvertDataHelpers.h:9).
    public static let repeaterFilter: UInt8 = 1 << 2

    /// Request: 0x80 (full keys wanted), filter, tag.
    public static func request(tag: UInt32, filter: UInt8 = repeaterFilter) -> Data {
        var w = ByteWriter()
        w.u8(0x80)
        w.u8(filter)
        w.u32(tag)
        return w.data
    }

    public struct Answer: Sendable, Equatable {
        /// ADV_TYPE_* of the answering node.
        public var nodeType: UInt8
        /// How well it heard the request, dB.
        public var heardMe: Double
        public var tag: UInt32
        /// Full key, or an 8-byte prefix if the request asked for prefixes.
        public var publicKey: Data

        public init(nodeType: UInt8, heardMe: Double, tag: UInt32, publicKey: Data) {
            self.nodeType = nodeType
            self.heardMe = heardMe
            self.tag = tag
            self.publicKey = publicKey
        }
    }

    /// Answer: 0x90 | node type, inbound SNR (int8 / 4), tag, key.
    public static func answer(_ payload: Data) -> Answer? {
        var r = ByteReader(payload)
        guard let first = try? r.u8(), first & 0xF0 == 0x90, let snr = try? r.i8(), let tag = try? r.u32(), r.remaining >= 8
        else { return nil }
        return Answer(nodeType: first & 0x0F, heardMe: Double(snr) / 4, tag: tag, publicKey: r.rest())
    }

    public static func answerPayload(_ a: Answer) -> Data {
        var w = ByteWriter()
        w.u8(0x90 | a.nodeType)
        w.i8(Int8(clamping: Int((a.heardMe * 4).rounded())))
        w.u32(a.tag)
        w.bytes(a.publicKey)
        return w.data
    }
}

public enum RadioFrame: Sendable, Equatable {
    case response(Response)
    case push(Push)

    public var name: String {
        switch self {
        case .response(let r):
            switch r {
            case .ok: "OK (0x00)"
            case .error: "ERROR (0x01)"
            case .contactsStart: "CONTACTS_START (0x02)"
            case .contact: "CONTACT (0x03)"
            case .endOfContacts: "END_OF_CONTACTS (0x04)"
            case .selfInfo: "SELF_INFO (0x05)"
            case .sent: "SENT (0x06)"
            case .contactMessage(let m): m.snr == nil ? "CONTACT_MSG_RECV (0x07)" : "CONTACT_MSG_RECV_V3 (0x10)"
            case .channelMessage(let m): m.snr == nil ? "CHANNEL_MSG_RECV (0x08)" : "CHANNEL_MSG_RECV_V3 (0x11)"
            case .noMoreMessages: "NO_MORE_MESSAGES (0x0a)"
            case .deviceInfo: "DEVICE_INFO (0x0d)"
            case .channelInfo: "CHANNEL_INFO (0x12)"
            case .currentTime: "CURR_TIME (0x09)"
            case .statsRadio, .statsPackets: "STATS (0x18)"
            case .tuningParams: "TUNING_PARAMS (0x17)"
            case .autoAddConfig: "AUTOADD_CONFIG (0x19)"
            case .defaultFloodScope: "DEFAULT_FLOOD_SCOPE (0x1c)"
            case .battAndStorage: "BATT_AND_STORAGE (0x0c)"
            }
        case .push(let p):
            switch p {
            case .advert: "ADVERT (0x80)"
            case .pathUpdated: "PATH_UPDATED (0x81)"
            case .contactDeleted: "CONTACT_DELETED (0x8f)"
            case .contactsFull: "CONTACTS_FULL (0x90)"
            case .sendConfirmed: "SEND_CONFIRMED (0x82)"
            case .messageWaiting: "MSG_WAITING (0x83)"
            case .rxLog: "LOG_RX_DATA (0x88)"
            case .newAdvert: "NEW_ADVERT (0x8a)"
            case .controlData: "CONTROL_DATA (0x8e)"
            case .traceData: "TRACE_DATA (0x89)"
            }
        }
    }
}
