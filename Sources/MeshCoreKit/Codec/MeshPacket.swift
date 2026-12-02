import Foundation

/// A raw mesh packet as received over the air, e.g. inside a `LOG_RX_DATA` push.
/// Layout: firmware `Dispatcher::tryParsePacket` (src/Dispatcher.cpp:150-186) and src/Packet.h:8-32.
public struct MeshPacket: Sendable, Equatable {
    /// `ROUTE_TYPE_*` (Packet.h:14-17).
    public enum RouteType: UInt8, Sendable, Equatable {
        case transportFlood = 0, flood = 1, direct = 2, transportDirect = 3

        public var hasTransportCodes: Bool { self == .transportFlood || self == .transportDirect }
    }

    /// `PAYLOAD_TYPE_ADVERT` (Packet.h:23).
    public static let payloadTypeAdvert: UInt8 = 0x04

    public var routeType: RouteType
    /// `PAYLOAD_TYPE_*`, 4 bits.
    public var payloadType: UInt8
    /// Payload version, 2 bits; the firmware rejects versions above 1 (`PAYLOAD_VER_1`).
    public var version: UInt8
    /// Two 16-bit transport codes, only for transport route types.
    public var transportCodes: [UInt16]?
    public var pathLength: PathLength
    public var path: Data
    public var payload: Data

    public init(
        routeType: RouteType, payloadType: UInt8, version: UInt8 = 0, transportCodes: [UInt16]? = nil,
        pathLength: PathLength, path: Data, payload: Data
    ) {
        self.routeType = routeType
        self.payloadType = payloadType
        self.version = version
        self.transportCodes = transportCodes
        self.pathLength = pathLength
        self.path = path
        self.payload = payload
    }
}

/// Advert payload (firmware src/Mesh.cpp:404-425 `createAdvert`, parsed at Mesh.cpp:252-260).
public struct AdvertPayload: Sendable, Equatable {
    public static let signatureSize = 64

    public var publicKey: Data
    /// Sender's clock when the advert was emitted; identifies one advert across its repeated copies.
    public var timestamp: UInt32
    public var signature: Data
    public var appData: Data

    public init(publicKey: Data, timestamp: UInt32, signature: Data, appData: Data) {
        self.publicKey = publicKey
        self.timestamp = timestamp
        self.signature = signature
        self.appData = appData
    }
}

extension FrameCodec {
    public static func decodePacket(_ raw: Data) throws -> MeshPacket {
        var r = ByteReader(raw)
        guard r.count > 0 else { throw FrameDecodingError.empty }
        let header = try r.u8()
        let version = header >> 6
        guard version <= 1 else { throw FrameDecodingError.invalidValue("packet version \(version)") }
        let route = MeshPacket.RouteType(rawValue: header & 0x03)!
        var codes: [UInt16]?
        if route.hasTransportCodes {
            let a = try r.data(2), b = try r.data(2)
            codes = [a, b].map { UInt16($0[$0.startIndex]) | UInt16($0[$0.startIndex + 1]) << 8 }
        }
        let pathLength = PathLength(raw: try r.u8())
        guard pathLength.raw >> 6 != 3 else { throw FrameDecodingError.invalidValue("path mode 3 (reserved)") }
        guard pathLength.byteCount <= maxPathSize else {
            throw FrameDecodingError.invalidValue(String(format: "path length 0x%02x", pathLength.raw))
        }
        let path = try r.data(pathLength.byteCount)
        return MeshPacket(
            routeType: route, payloadType: (header >> 2) & 0x0F, version: version, transportCodes: codes,
            pathLength: pathLength, path: path, payload: r.rest())
    }

    public static func encode(_ packet: MeshPacket) -> Data {
        var w = ByteWriter()
        w.u8(packet.version << 6 | (packet.payloadType & 0x0F) << 2 | packet.routeType.rawValue)
        if packet.routeType.hasTransportCodes {
            for code in packet.transportCodes ?? [0, 0] {
                w.u8(UInt8(truncatingIfNeeded: code))
                w.u8(UInt8(truncatingIfNeeded: code >> 8))
            }
        }
        w.u8(packet.pathLength.raw)
        w.bytes(packet.path)
        w.bytes(packet.payload)
        return w.data
    }

    public static func decodeAdvert(_ payload: Data) throws -> AdvertPayload {
        var r = ByteReader(payload)
        return AdvertPayload(
            publicKey: try r.data(publicKeySize), timestamp: try r.u32(),
            signature: try r.data(AdvertPayload.signatureSize), appData: r.rest())
    }

    public static func encode(_ advert: AdvertPayload) -> Data {
        var w = ByteWriter()
        w.padded(advert.publicKey, publicKeySize)
        w.u32(advert.timestamp)
        w.padded(advert.signature, AdvertPayload.signatureSize)
        w.bytes(advert.appData)
        return w.data
    }
}
