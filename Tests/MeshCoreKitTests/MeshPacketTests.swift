import Foundation
@testable import MeshCoreKit
import Testing

@Suite struct MeshPacketTests {
    static let advert = AdvertPayload(
        publicKey: Data((0..<32).map { UInt8($0) }), timestamp: 1_767_225_600,
        signature: Data(repeating: 0x5e, count: 64), appData: Data([0x81, 0x52]))

    @Test(arguments: [
        MeshPacket(routeType: .direct, payloadType: 4, pathLength: PathLength(hops: 0, hashSize: 1), path: Data(), payload: Data([1, 2])),
        MeshPacket(routeType: .flood, payloadType: 4, pathLength: PathLength(hops: 2, hashSize: 2), path: Data([1, 2, 3, 4]), payload: Data([9])),
        MeshPacket(routeType: .transportFlood, payloadType: 5, version: 1, transportCodes: [0x1234, 0xabcd],
                   pathLength: PathLength(hops: 1, hashSize: 1), path: Data([7]), payload: Data()),
    ])
    func roundTrip(_ packet: MeshPacket) throws {
        #expect(try FrameCodec.decodePacket(FrameCodec.encode(packet)) == packet)
    }

    @Test func headerBits() throws {
        // header 0x11 = version 0, payload type 4 (advert), route type 1 (flood)
        let packet = try FrameCodec.decodePacket(Data([0x11, 0x01, 0xaa, 0xff]))
        #expect(packet.routeType == .flood)
        #expect(packet.payloadType == MeshPacket.payloadTypeAdvert)
        #expect(packet.pathLength.hops == 1)
        #expect(packet.path == Data([0xaa]))
        #expect(packet.payload == Data([0xff]))
    }

    @Test func transportCodesAreLittleEndian() throws {
        let packet = try FrameCodec.decodePacket(Data([0x14, 0x34, 0x12, 0xcd, 0xab, 0x00]))
        #expect(packet.transportCodes == [0x1234, 0xabcd])
    }

    @Test func rejectsUnsupportedVersionAndPathMode() {
        #expect(throws: FrameDecodingError.invalidValue("packet version 2")) { try FrameCodec.decodePacket(Data([0x80, 0x00])) }
        #expect(throws: FrameDecodingError.invalidValue("path mode 3 (reserved)")) { try FrameCodec.decodePacket(Data([0x11, 0xc0])) }
    }

    @Test func rejectsTruncatedPath() {
        #expect(throws: FrameDecodingError.tooShort(expected: 4, actual: 3)) { try FrameCodec.decodePacket(Data([0x11, 0x02, 0xaa])) }
    }

    @Test func advertPayloadRoundTrip() throws {
        #expect(try FrameCodec.decodeAdvert(FrameCodec.encode(Self.advert)) == Self.advert)
        #expect(FrameCodec.encode(Self.advert).count == 32 + 4 + 64 + 2)
    }
}
