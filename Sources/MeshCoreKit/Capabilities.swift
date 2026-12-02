/// What a radio's companion firmware supports, from the protocol version it reports in DEVICE_INFO
/// (FIRMWARE_VER_CODE). Versions come from the firmware history: the first companion release containing each
/// command, and FIRMWARE_VER_CODE at that release's tag (they match the firmware's own "v8+"/"v10+" comments).
public struct Capabilities: Sendable, Equatable {
    public let protocolVersion: Int

    public init(protocolVersion: Int) { self.protocolVersion = protocolVersion }

    /// Messages with SNR (V3), ping (trace), device clock: 1.4.0.
    public static let minimum = 3
    public static let minimumRelease = "1.4"

    public enum Feature: Sendable, CaseIterable {
        case locationAndAutoAddMode, battery, airtimeLimit, discoveryAndStats, pathHashSize, defaultRegion

        /// Protocol version and first companion release.
        public var requirement: (version: Int, release: String) {
            switch self {
            case .locationAndAutoAddMode: (4, "1.5")    // CMD_SET_OTHER_PARAMS
            case .battery: (6, "1.7.1")                 // CMD_GET_BATT_AND_STORAGE
            case .airtimeLimit: (7, "1.7.3")            // CMD_GET_TUNING_PARAMS
            case .discoveryAndStats: (8, "1.10")        // CMD_SEND_CONTROL_DATA, CMD_GET_STATS, CMD_*_AUTOADD_CONFIG
            case .pathHashSize: (10, "1.14")            // CMD_SET_PATH_HASH_MODE, DEVICE_INFO byte 81
            case .defaultRegion: (11, "1.15")           // CMD_*_DEFAULT_FLOOD_SCOPE
            }
        }

        public var label: String {
            switch self {
            case .locationAndAutoAddMode: "location sharing and auto-add"
            case .battery: "battery"
            case .airtimeLimit: "airtime limit"
            case .discoveryAndStats: "discovery, airtime and noise readings, auto-add rules"
            case .pathHashSize: "path hash size"
            case .defaultRegion: "default region"
            }
        }
    }

    public var isSupported: Bool { protocolVersion >= Self.minimum }

    public func supports(_ feature: Feature) -> Bool { protocolVersion >= feature.requirement.version }

    /// Features this radio lacks, oldest requirement first.
    public var missing: [Feature] { Feature.allCases.filter { !supports($0) } }
}
