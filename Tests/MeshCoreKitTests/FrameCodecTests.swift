import Foundation
@testable import MeshCoreKit
import Testing

func hex(_ text: String) -> Data {
    let digits = text.filter { !$0.isWhitespace }
    var data = Data()
    var index = digits.startIndex
    while index < digits.endIndex {
        let next = digits.index(index, offsetBy: 2)
        data.append(UInt8(digits[index..<next], radix: 16)!)
        index = next
    }
    return data
}

/// Byte examples published on the spec page (https://docs.meshcore.io/companion_protocol/):
/// an oracle independent of this codec.
@Suite struct SpecExampleTests {
    @Test func appStart() throws {
        let bytes = hex("01 00 00 00 00 00 00 00 6d 63 63 6c 69")
        #expect(try FrameCodec.decodeCommand(bytes) == .appStart(appName: "mccli"))
        #expect(FrameCodec.encode(.appStart(appName: "mccli")) == bytes)
    }

    @Test func deviceQuery() throws {
        #expect(try FrameCodec.decodeCommand(hex("16 03")) == .deviceQuery(appVersion: 3))
        #expect(FrameCodec.encode(.deviceQuery(appVersion: 3)) == hex("16 03"))
    }

    @Test func sendChannelMessage() throws {
        let bytes = hex("03 00 01 D2 02 96 49 48 65 6C 6C 6F")
        let command = Command.sendChannelText(channel: 1, timestamp: 1_234_567_890, text: "Hello")
        #expect(try FrameCodec.decodeCommand(bytes) == command)
        #expect(FrameCodec.encode(command) == bytes)
    }
}

@Suite struct FrameCodecTests {
    static let key = Data((0..<32).map { UInt8($0) })

    static let contact = ContactFrame(
        publicKey: key, type: .repeater, flags: 0, outPathLength: PathLength(hops: 2, hashSize: 1),
        outPath: Data([0xaa, 0xbb]), name: "Rocca", lastAdvertTimestamp: 1_767_225_600,
        latitude: 45_070_300, longitude: 7_686_900, lastModified: 1_767_225_601)

    @Test(arguments: [
        Command.appStart(appName: "MeshMac"),
        .deviceQuery(appVersion: 3),
        .getContacts(since: nil),
        .getContacts(since: 1_767_225_600),
        .syncNextMessage,
        .sendText(type: .plain, attempt: 0, timestamp: 1_767_225_600, recipientPrefix: Data([1, 2, 3, 4, 5, 6]), text: "hello from the mesh"),
        .sendChannelText(channel: 0, timestamp: 1_767_225_600, text: "good evening everyone"),
        .sendSelfAdvert(.zeroHop),
        .sendSelfAdvert(.flood),
        .getChannel(index: 3),
    ])
    func commandRoundTrip(_ command: Command) throws {
        #expect(try FrameCodec.decodeCommand(FrameCodec.encode(command)) == command)
    }

    @Test(arguments: [
        RadioFrame.response(.ok(value: nil)),
        .response(.ok(value: 7)),
        .response(.error(code: 2)),
        .response(.contactsStart(total: 2)),
        .response(.contact(contact)),
        .response(.endOfContacts(mostRecentLastModified: 1_767_225_601)),
        .response(.selfInfo(SelfInfo(
            advertType: .chat, txPower: 10, maxTxPower: 22, publicKey: key, latitude: 0, longitude: 0,
            multiAcks: 0, advertLocationPolicy: 0, telemetryModes: 0, manualAddContacts: 0,
            frequencyKHz: 869_495, bandwidthHz: 62_500, spreadingFactor: 8, codingRate: 8, name: "MeshCore-Base"))),
        .response(.deviceInfo(DeviceInfoFrame(
            firmwareVersion: 14, maxContactsHalf: 175, maxChannels: 40, blePin: 123_456,
            buildDate: "15-Oct-2026", model: "Heltec V4", version: "v1.18.0", clientRepeat: 0, pathHashMode: 1))),
        .response(.sent(flood: true, expectedAck: 0x1234_5678, timeoutMilliseconds: 12_000)),
        .response(.contactMessage(ContactMessage(
            snr: 6.25, senderPrefix: Data([1, 2, 3, 4, 5, 6]), pathLength: .unknown, textType: .plain,
            timestamp: 1_767_225_600, text: "are you there?"))),
        .response(.contactMessage(ContactMessage(
            snr: nil, senderPrefix: Data([1, 2, 3, 4, 5, 6]), pathLength: PathLength(hops: 1, hashSize: 2),
            textType: .signedPlain, timestamp: 1, signedExtra: Data([9, 9, 9, 9]), text: "signed"))),
        .response(.channelMessage(ChannelMessage(
            snr: -3.5, channel: 0, pathLength: PathLength(hops: 3, hashSize: 1), textType: .plain,
            timestamp: 1_767_225_600, text: "Marco: hi!"))),
        .response(.noMoreMessages),
        .response(.channelInfo(index: 0, name: "Public", secret: Data(repeating: 0x5c, count: 16))),
        .push(.advert(publicKey: key)),
        .push(.pathUpdated(publicKey: key)),
        .push(.sendConfirmed(ack: 0x1234_5678, roundTripMilliseconds: 2_345)),
        .push(.messageWaiting),
        .push(.rxLog(snr: 7.5, rssi: -92, raw: Data([0x11, 0x22, 0x33]))),
        .push(.newAdvert(contact)),
    ])
    func radioFrameRoundTrip(_ frame: RadioFrame) throws {
        #expect(try FrameCodec.decodeRadioFrame(FrameCodec.encode(frame)) == frame)
    }

    @Test func contactFrameIs148Bytes() {
        #expect(FrameCodec.encode(.response(.contact(Self.contact))).count == 148)
    }

    @Test func deviceInfoWithoutOptionalBytes() throws {
        var bytes = FrameCodec.encode(.response(.deviceInfo(DeviceInfoFrame(
            firmwareVersion: 8, maxContactsHalf: 50, maxChannels: 8, blePin: 0,
            buildDate: "x", model: "y", version: "z", clientRepeat: nil, pathHashMode: nil))))
        #expect(bytes.count == 80)
        bytes.append(1)
        guard case .response(.deviceInfo(let info)) = try FrameCodec.decodeRadioFrame(bytes) else {
            Issue.record("not device info")
            return
        }
        #expect(info.clientRepeat == 1)
        #expect(info.pathHashMode == nil)
    }

    @Test func pathLengthEncoding() {
        #expect(PathLength(raw: 0x40).hops == 0)
        #expect(PathLength(raw: 0x40).hashSize == 2)
        #expect(PathLength(raw: 0x83).hops == 3)
        #expect(PathLength(raw: 0x83).hashSize == 3)
        #expect(PathLength(raw: 0x83).byteCount == 9)
        #expect(PathLength.unknown.isUnknown)
        #expect(PathLength.unknown.byteCount == 0)
    }

    @Test func truncatedUTF8NameIsDecodedLeniently() throws {
        // The firmware truncates names by bytes, which can cut an emoji in half.
        var frame = FrameCodec.encode(.response(.contact(Self.contact)))
        let nameOffset = 1 + 32 + 3 + 64
        frame.replaceSubrange(nameOffset..<nameOffset + 4, with: [0x41, 0xf0, 0x9f, 0x00])
        guard case .response(.contact(let decoded)) = try FrameCodec.decodeRadioFrame(frame) else {
            Issue.record("not a contact")
            return
        }
        #expect(decoded.name == "A\u{FFFD}")
    }

    @Test(arguments: [
        ("", FrameDecodingError.empty),
        ("7f", .unknownCode(0x7f)),
        ("02 01 00", .unexpectedLength(allowed: [5], actual: 3)),
        ("03 00", .unexpectedLength(allowed: [148], actual: 2)),
        ("05 01", .tooShort(expected: 58, actual: 2)),
        ("0d 0e", .unexpectedLength(allowed: [80, 81, 82], actual: 2)),
    ])
    func malformedRadioFrames(_ bytes: String, _ error: FrameDecodingError) {
        #expect(throws: error) { try FrameCodec.decodeRadioFrame(hex(bytes)) }
    }

    @Test func malformedCommands() {
        #expect(throws: FrameDecodingError.tooShort(expected: 8, actual: 3)) { try FrameCodec.decodeCommand(hex("01 00 00")) }
        #expect(throws: FrameDecodingError.invalidValue("channel text type 1")) {
            try FrameCodec.decodeCommand(hex("03 01 00 00 00 00 00"))
        }
    }

    @Test func snrIsQuarterDecibels() {
        #expect(FrameCodec.decodeSNR(-14) == -3.5)
        #expect(FrameCodec.encodeSNR(7.5) == 30)
    }
}
