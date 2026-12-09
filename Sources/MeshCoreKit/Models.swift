import Foundation

/// Kind of node, as shown in the contact list.
public enum ContactType: String, Sendable, Equatable, CaseIterable {
    case companion
    case repeater
    case room
    case sensor
    case unknown

    public init(_ advertType: AdvertType) {
        self = switch advertType {
        case .chat: .companion
        case .repeater: .repeater
        case .room: .room
        case .sensor: .sensor
        case .none, .other: .unknown
        }
    }

    /// Repeaters and room servers pass packets on (and answer pings); companions and sensors do not.
    public var relays: Bool { self == .repeater || self == .room }
}

/// A node known to the radio.
public struct Contact: Sendable, Equatable {
    public var publicKey: Data
    public var name: String
    public var type: ContactType
    /// Hops of the route the radio uses to reach this contact; nil = no known route.
    public var routeHops: Int?
    /// Hops travelled by the last advert heard from this contact, when one was heard.
    public var lastAdvertHops: Int?
    /// SNR of the last advert heard, in dB, when known.
    public var lastAdvertSNR: Double?
    public var latitude: Double?
    public var longitude: Double?
    /// When the radio last heard this contact (advert, message or route), on the radio's clock, seconds
    /// since 1970: the contact's `lastmod` (firmware BaseChatMesh.cpp:198/240/294/357).
    public var lastHeard: UInt32?
    /// IDs of the repeaters on the route, from my side outward (`routeHops` entries of `routeHashSize` bytes).
    public var routePath = Data()
    public var routeHashSize = 1

    public init(
        publicKey: Data, name: String, type: ContactType, routeHops: Int?,
        lastAdvertHops: Int? = nil, lastAdvertSNR: Double? = nil,
        latitude: Double? = nil, longitude: Double? = nil, lastHeard: UInt32? = nil
    ) {
        self.lastHeard = lastHeard
        self.publicKey = publicKey
        self.name = name
        self.type = type
        self.routeHops = routeHops
        self.lastAdvertHops = lastAdvertHops
        self.lastAdvertSNR = lastAdvertSNR
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Heard directly: the last advert arrived with 0 hops.
    public var isNeighbour: Bool { lastAdvertHops == 0 }
}

/// Identity of the connected radio.
public struct DeviceInfo: Sendable, Equatable {
    /// Bluetooth name the app connected to (e.g. `MeshCore-…`).
    public var name: String
    /// Node name the radio reports in SELF_INFO.
    public var nodeName: String
    public var publicKey: [UInt8]
    public var radio: RadioParameters?
    /// Companion protocol version (DEVICE_INFO), which decides the features available.
    public var capabilities = Capabilities(protocolVersion: Capabilities.minimum)
    /// Board model (DEVICE_INFO), e.g. `Heltec V4 OLED`.
    public var model: String?
    /// From SELF_INFO / DEVICE_INFO, for the settings panel.
    public var txPower: Int?
    public var maxTxPower: Int?
    public var shareLocation: Bool?
    public var manualAddContacts: Bool?
    public var pathHashSize: Int?
    public var maxContacts: Int?
    /// SELF_INFO fields resent unchanged with SET_OTHER_PARAMS.
    public var telemetryModes: UInt8 = 0
    public var multiAcks: UInt8 = 0
    /// My radio's position (SELF_INFO), nil when not set (0, 0). Memory only.
    public var latitude: Double?
    public var longitude: Double?

    public init(
        name: String, nodeName: String, publicKey: [UInt8], radio: RadioParameters? = nil,
        latitude: Double? = nil, longitude: Double? = nil
    ) {
        self.name = name
        self.nodeName = nodeName
        self.publicKey = publicKey
        self.radio = radio
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Settings read with GET_TUNING_PARAMS, GET_AUTOADD_CONFIG, GET_DEFAULT_FLOOD_SCOPE and GET_BATT_AND_STORAGE.
/// nil fields: the radio's firmware does not support reading them (see `Capabilities`).
public struct RadioSettingsReport: Sendable, Equatable {
    public var rxDelay: Double?
    public var airtimeFactor: Double?
    public var autoAddConfig: UInt8?
    public var autoAddMaxHops: UInt8?
    public var defaultScope: String?
    public var batteryMillivolts: UInt16?

    public init(
        rxDelay: Double? = nil, airtimeFactor: Double? = nil, autoAddConfig: UInt8? = nil, autoAddMaxHops: UInt8? = nil,
        defaultScope: String? = nil, batteryMillivolts: UInt16? = nil
    ) {
        self.rxDelay = rxDelay
        self.airtimeFactor = airtimeFactor
        self.autoAddConfig = autoAddConfig
        self.autoAddMaxHops = autoAddMaxHops
        self.defaultScope = defaultScope
        self.batteryMillivolts = batteryMillivolts
    }
}

/// LoRa settings reported in SELF_INFO.
public struct RadioParameters: Sendable, Equatable {
    public var frequencyKHz: UInt32
    public var bandwidthHz: UInt32
    public var spreadingFactor: UInt8
    public var codingRate: UInt8

    public init(frequencyKHz: UInt32, bandwidthHz: UInt32, spreadingFactor: UInt8, codingRate: UInt8) {
        self.frequencyKHz = frequencyKHz
        self.bandwidthHz = bandwidthHz
        self.spreadingFactor = spreadingFactor
        self.codingRate = codingRate
    }

    public init(_ info: SelfInfo) {
        self.init(
            frequencyKHz: info.frequencyKHz, bandwidthHz: info.bandwidthHz,
            spreadingFactor: info.spreadingFactor, codingRate: info.codingRate)
    }

    /// EU/UK Narrow: firmware default (platformio.ini:29-31) and community preset. The coding rate is not part
    /// of the comparison: each LoRa packet header carries its own.
    public static let euUKNarrow = RadioParameters(frequencyKHz: 869_618, bandwidthHz: 62_500, spreadingFactor: 8, codingRate: 8)
}

extension Contact {
    /// A contact as the radio describes it (CONTACT / NEW_ADVERT frame).
    public init(_ frame: ContactFrame) {
        self.init(
            publicKey: frame.publicKey, name: frame.name, type: ContactType(frame.type),
            routeHops: frame.outPathLength.isUnknown ? nil : frame.outPathLength.hops,
            latitude: frame.latitude == 0 && frame.longitude == 0 ? nil : Double(frame.latitude) / 1e6,
            longitude: frame.latitude == 0 && frame.longitude == 0 ? nil : Double(frame.longitude) / 1e6,
            lastHeard: frame.lastModified)
        if !frame.outPathLength.isUnknown {
            routePath = frame.outPath
            routeHashSize = frame.outPathLength.hashSize
        }
    }

    /// Updates what the radio owns (name, type, route, position), keeping what the app observed (last advert).
    public mutating func update(from frame: ContactFrame) {
        let observedHops = lastAdvertHops
        let observedSNR = lastAdvertSNR
        self = Contact(frame)
        lastAdvertHops = observedHops
        lastAdvertSNR = observedSNR
    }
}
