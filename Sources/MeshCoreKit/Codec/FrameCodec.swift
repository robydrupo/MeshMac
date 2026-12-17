import Foundation

/// Encodes and decodes companion-protocol frames. Pure functions; layouts and sources are in `Frames.swift`.
public enum FrameCodec {
    static let publicKeySize = 32          // src/MeshCore.h:8
    static let maxPathSize = 64            // src/MeshCore.h:22
    static let contactFrameSize = 148      // 1 + 32 + 3 + 64 + 32 + 16

    // MARK: Commands

    public static func encode(_ command: Command) -> Data {
        var w = ByteWriter()
        switch command {
        case .appStart(let appName):
            w.u8(0x01)
            w.bytes(Data(repeating: 0, count: 7))
            w.string(appName)
        case .deviceQuery(let version):
            w.u8(0x16)
            w.u8(version)
        case .getContacts(let since):
            w.u8(0x04)
            if let since { w.u32(since) }
        case .syncNextMessage:
            w.u8(0x0A)
        case .sendText(let type, let attempt, let timestamp, let prefix, let text):
            w.u8(0x02)
            w.u8(type.raw)
            w.u8(attempt)
            w.u32(timestamp)
            w.padded(prefix, 6)
            w.string(text)
        case .sendChannelText(let channel, let timestamp, let text):
            w.u8(0x03)
            w.u8(TextType.plain.raw)
            w.u8(channel)
            w.u32(timestamp)
            w.string(text)
        case .sendSelfAdvert(let mode):
            w.u8(0x07)
            w.u8(mode == .flood ? 1 : 0)
        case .getChannel(let index):
            w.u8(0x1F)
            w.u8(index)
        case .setChannel(let index, let name, let secret):
            w.u8(0x20)
            w.u8(index)
            w.fixedString(name, 32)
            w.padded(secret, 16)
        case .addContact(let key, let type, let name):
            w.u8(0x09)
            w.padded(key, 32)
            w.u8(type.raw)
            w.u8(0)  // flags
            w.u8(0xFF)  // no route yet
            w.padded(Data(), 64)
            w.fixedString(name, 32)
            w.u32(0)  // last advert
            w.i32(0)  // lat
            w.i32(0)  // lon
        case .getDeviceTime:
            w.u8(0x05)
        case .sendControlData(let payload):
            w.u8(0x37)
            w.bytes(payload)
        case .getStats(let type):
            w.u8(0x38)
            w.u8(type)
        case .getTuningParams: w.u8(0x2B)
        case .setTxPower(let dBm):
            w.u8(0x0C)
            w.i8(dBm)
        case .setTuningParams(let rx, let af):
            w.u8(0x15)
            w.u32(UInt32((rx * 1000).rounded()))
            w.u32(UInt32((af * 1000).rounded()))
        case .setOtherParams(let manual, let telemetry, let location, let multiAcks):
            w.u8(0x26)
            w.u8(manual)
            w.u8(telemetry)
            w.u8(location)
            w.u8(multiAcks)
        case .setAutoAddConfig(let config, let hops):
            w.u8(0x3A)
            w.u8(config)
            w.u8(hops)
        case .setDefaultFloodScope(let name, let key):
            w.u8(0x3F)
            if let name, let key {
                w.fixedString(name, 31)
                w.padded(key, 16)
            }
        case .setFloodScope(let key):
            // MyMesh.cpp:1978-1985: sub-command 0, then the 16-byte key; no key = reset the override.
            w.u8(0x36)
            w.u8(0)
            if let key { w.padded(key, 16) }
        case .setPathHashMode(let mode):
            w.u8(0x3D)
            w.u8(0)
            w.u8(mode)
        case .getAutoAddConfig: w.u8(0x3B)
        case .getDefaultFloodScope: w.u8(0x40)
        case .getBattAndStorage: w.u8(0x14)
        case .sendTracePath(let tag, let auth, let flags, let path):
            w.u8(0x24)
            w.u32(tag)
            w.u32(auth)
            w.u8(flags)
            w.bytes(path)
        }
        return w.data
    }

    public static func decodeCommand(_ data: Data) throws -> Command {
        var r = ByteReader(data)
        guard r.count > 0 else { throw FrameDecodingError.empty }
        let code = try r.u8()
        switch code {
        case 0x01:
            try atLeast(8, data)
            _ = try r.data(7)
            return .appStart(appName: r.restString())
        case 0x16:
            try exactly([2], data)
            return .deviceQuery(appVersion: try r.u8())
        case 0x04:
            try exactly([1, 5], data)
            return .getContacts(since: data.count == 5 ? try r.u32() : nil)
        case 0x0A:
            try exactly([1], data)
            return .syncNextMessage
        case 0x02:
            try atLeast(13, data)
            let type = TextType(raw: try r.u8())
            let attempt = try r.u8()
            let timestamp = try r.u32()
            let prefix = try r.data(6)
            return .sendText(type: type, attempt: attempt, timestamp: timestamp, recipientPrefix: prefix, text: r.restString())
        case 0x03:
            try atLeast(7, data)
            let type = try r.u8()
            guard type == TextType.plain.raw else { throw FrameDecodingError.invalidValue("channel text type \(type)") }
            let channel = try r.u8()
            let timestamp = try r.u32()
            return .sendChannelText(channel: channel, timestamp: timestamp, text: r.restString())
        case 0x07:
            try exactly([1, 2], data)
            let flag: UInt8 = data.count == 2 ? try r.u8() : 0
            return .sendSelfAdvert(flag == 1 ? .flood : .zeroHop)
        case 0x1F:
            try exactly([2], data)
            return .getChannel(index: try r.u8())
        case 0x20:
            // A 32-byte key (2 + 32 + 32) is refused by firmware 1.18; only 128-bit keys (MyMesh.cpp:1767-1774).
            try exactly([2 + 32 + 16], data)
            return .setChannel(index: try r.u8(), name: try r.fixedString(32), secret: try r.data(16))
        case 0x09:
            try exactly([1 + 32 + 3 + 64 + 32 + 4 + 8], data)
            let key = try r.data(32)
            let type = AdvertType(raw: try r.u8())
            _ = try r.u8()
            guard try r.u8() == 0xFF else { throw FrameDecodingError.invalidValue("add_contact with a route") }
            _ = try r.data(64)
            let name = try r.fixedString(32)
            guard try r.u32() == 0, try r.i32() == 0, try r.i32() == 0 else {
                throw FrameDecodingError.invalidValue("add_contact with a last advert or position")
            }
            return .addContact(publicKey: key, type: type, name: name)
        case 0x05:
            try exactly([1], data)
            return .getDeviceTime
        case 0x0C:
            try exactly([2], data)
            return .setTxPower(dBm: try r.i8())
        case 0x15:
            try exactly([9], data)
            return .setTuningParams(rxDelay: Double(try r.u32()) / 1000, airtimeFactor: Double(try r.u32()) / 1000)
        case 0x26:
            try exactly([5], data)
            return .setOtherParams(manualAdd: try r.u8(), telemetry: try r.u8(), advertLocationPolicy: try r.u8(), multiAcks: try r.u8())
        case 0x3A:
            try exactly([3], data)
            return .setAutoAddConfig(config: try r.u8(), maxHops: try r.u8())
        case 0x3F:
            try exactly([1, 48], data)
            if data.count == 1 { return .setDefaultFloodScope(name: nil, key: nil) }
            return .setDefaultFloodScope(name: try r.fixedString(31), key: try r.data(16))
        case 0x36:
            try exactly([2, 18], data)
            guard try r.u8() == 0 else { throw FrameDecodingError.invalidValue("flood scope sub-command") }
            return .setFloodScope(key: data.count == 2 ? nil : try r.data(16))
        case 0x3D:
            try exactly([3], data)
            guard try r.u8() == 0 else { throw FrameDecodingError.invalidValue("path hash mode sub-command") }
            return .setPathHashMode(try r.u8())
        case 0x2B, 0x3B, 0x40, 0x14:
            try exactly([1], data)
            return [0x2B: Command.getTuningParams, 0x3B: .getAutoAddConfig, 0x40: .getDefaultFloodScope, 0x14: .getBattAndStorage][code]!
        case 0x24:
            try atLeast(11, data)
            return .sendTracePath(tag: try r.u32(), auth: try r.u32(), flags: try r.u8(), path: r.rest())
        case 0x38:
            try exactly([2], data)
            return .getStats(type: try r.u8())
        case 0x37:
            try atLeast(2, data)
            let payload = r.rest()
            guard payload[payload.startIndex] & 0x80 != 0 else { throw FrameDecodingError.invalidValue("control payload type") }
            return .sendControlData(payload)
        default:
            throw FrameDecodingError.unknownCode(code)
        }
    }

    // MARK: Radio frames

    public static func encode(_ frame: RadioFrame) -> Data {
        var w = ByteWriter()
        switch frame {
        case .response(let response):
            switch response {
            case .ok(let value):
                w.u8(0x00)
                if let value { w.u32(value) }
            case .error(let code):
                w.u8(0x01)
                if let code { w.u8(code) }
            case .contactsStart(let total):
                w.u8(0x02)
                w.u32(total)
            case .contact(let contact):
                w.u8(0x03)
                writeContact(contact, into: &w)
            case .endOfContacts(let lastmod):
                w.u8(0x04)
                w.u32(lastmod)
            case .selfInfo(let s):
                w.u8(0x05)
                w.u8(s.advertType.raw)
                w.u8(s.txPower)
                w.u8(s.maxTxPower)
                w.padded(s.publicKey, publicKeySize)
                w.i32(s.latitude)
                w.i32(s.longitude)
                w.u8(s.multiAcks)
                w.u8(s.advertLocationPolicy)
                w.u8(s.telemetryModes)
                w.u8(s.manualAddContacts)
                w.u32(s.frequencyKHz)
                w.u32(s.bandwidthHz)
                w.u8(s.spreadingFactor)
                w.u8(s.codingRate)
                w.string(s.name)
            case .sent(let flood, let ack, let timeout):
                w.u8(0x06)
                w.u8(flood ? 1 : 0)
                w.u32(ack)
                w.u32(timeout)
            case .contactMessage(let m):
                if let snr = m.snr {
                    w.u8(0x10)
                    w.i8(encodeSNR(snr))
                    w.u8(0)
                    w.u8(0)
                } else {
                    w.u8(0x07)
                }
                w.padded(m.senderPrefix, 6)
                w.u8(m.pathLength.raw)
                w.u8(m.textType.raw)
                w.u32(m.timestamp)
                if m.textType == .signedPlain { w.padded(m.signedExtra ?? Data(), 4) }
                w.string(m.text)
            case .channelMessage(let m):
                if let snr = m.snr {
                    w.u8(0x11)
                    w.i8(encodeSNR(snr))
                    w.u8(0)
                    w.u8(0)
                } else {
                    w.u8(0x08)
                }
                w.u8(m.channel)
                w.u8(m.pathLength.raw)
                w.u8(m.textType.raw)
                w.u32(m.timestamp)
                w.string(m.text)
            case .noMoreMessages:
                w.u8(0x0A)
            case .channelInfo(let index, let name, let secret):
                w.u8(0x12)
                w.u8(index)
                w.fixedString(name, 32)
                w.padded(secret, 16)
            case .currentTime(let time):
                w.u8(0x09)
                w.u32(time)
            case .tuningParams(let rx, let af):
                w.u8(0x17)
                w.u32(UInt32((rx * 1000).rounded()))
                w.u32(UInt32((af * 1000).rounded()))
            case .autoAddConfig(let config, let hops):
                w.u8(0x19)
                w.u8(config)
                w.u8(hops)
            case .defaultFloodScope(let name, let key):
                w.u8(0x1C)
                if let name, let key {
                    w.fixedString(name, 31)
                    w.padded(key, 16)
                }
            case .battAndStorage(let mv, let used, let total):
                w.u8(0x0C)
                w.u16(mv)
                w.u32(used)
                w.u32(total)
            case .statsPackets(let p):
                w.u8(0x18)
                w.u8(2)
                for v in [p.received, p.sent, p.sentFlood, p.sentDirect, p.receivedFlood, p.receivedDirect, p.receiveErrors] { w.u32(v) }
            case .statsRadio(let noise, let rssi, let snr, let tx, let rx):
                w.u8(0x18)
                w.u8(1)
                w.i16(noise)
                w.i8(rssi)
                w.i8(encodeSNR(snr))
                w.u32(tx)
                w.u32(rx)
            case .deviceInfo(let d):
                w.u8(0x0D)
                w.u8(d.firmwareVersion)
                w.u8(d.maxContactsHalf)
                w.u8(d.maxChannels)
                w.u32(d.blePin)
                w.fixedString(d.buildDate, 12)
                w.fixedString(d.model, 40)
                w.fixedString(d.version, 20)
                if let repeatByte = d.clientRepeat {
                    w.u8(repeatByte)
                    if let mode = d.pathHashMode { w.u8(mode) }
                }
            }
        case .push(let push):
            switch push {
            case .advert(let key):
                w.u8(0x80)
                w.padded(key, publicKeySize)
            case .pathUpdated(let key):
                w.u8(0x81)
                w.padded(key, publicKeySize)
            case .contactDeleted(let key):
                w.u8(0x8F)
                w.padded(key, publicKeySize)
            case .contactsFull:
                w.u8(0x90)
            case .sendConfirmed(let ack, let trip):
                w.u8(0x82)
                w.u32(ack)
                w.u32(trip)
            case .messageWaiting:
                w.u8(0x83)
            case .rxLog(let snr, let rssi, let raw):
                w.u8(0x88)
                w.i8(encodeSNR(snr))
                w.i8(rssi)
                w.bytes(raw)
            case .newAdvert(let contact):
                w.u8(0x8A)
                writeContact(contact, into: &w)
            case .traceData(let t):
                w.u8(0x89)
                w.u8(0)
                w.u8(UInt8(t.path.count))
                w.u8(t.flags)
                w.u32(t.tag)
                w.u32(t.auth)
                w.bytes(t.path)
                for snr in t.snrs { w.i8(encodeSNR(snr)) }
                w.i8(encodeSNR(t.finalSNR))
            case .controlData(let snr, let rssi, let path, let payload):
                w.u8(0x8E)
                w.i8(encodeSNR(snr))
                w.i8(rssi)
                w.u8(path.raw)
                w.bytes(payload)
            }
        }
        return w.data
    }

    public static func decodeRadioFrame(_ data: Data) throws -> RadioFrame {
        var r = ByteReader(data)
        guard r.count > 0 else { throw FrameDecodingError.empty }
        let code = try r.u8()
        switch code {
        case 0x00:
            try exactly([1, 5], data)
            return .response(.ok(value: data.count == 5 ? try r.u32() : nil))
        case 0x01:
            try exactly([1, 2], data)
            return .response(.error(code: data.count == 2 ? try r.u8() : nil))
        case 0x02:
            try exactly([5], data)
            return .response(.contactsStart(total: try r.u32()))
        case 0x03:
            return .response(.contact(try readContact(&r, data)))
        case 0x04:
            try exactly([5], data)
            return .response(.endOfContacts(mostRecentLastModified: try r.u32()))
        case 0x05:
            try atLeast(58, data)
            return .response(.selfInfo(SelfInfo(
                advertType: AdvertType(raw: try r.u8()),
                txPower: try r.u8(),
                maxTxPower: try r.u8(),
                publicKey: try r.data(publicKeySize),
                latitude: try r.i32(),
                longitude: try r.i32(),
                multiAcks: try r.u8(),
                advertLocationPolicy: try r.u8(),
                telemetryModes: try r.u8(),
                manualAddContacts: try r.u8(),
                frequencyKHz: try r.u32(),
                bandwidthHz: try r.u32(),
                spreadingFactor: try r.u8(),
                codingRate: try r.u8(),
                name: r.restString()
            )))
        case 0x06:
            try exactly([10], data)
            return .response(.sent(flood: try r.u8() == 1, expectedAck: try r.u32(), timeoutMilliseconds: try r.u32()))
        case 0x07, 0x10:
            let v3 = code == 0x10
            try atLeast(v3 ? 16 : 13, data)
            let snr: Double? = v3 ? decodeSNR(try r.i8()) : nil
            if v3 { _ = try r.data(2) }  // reserved
            let prefix = try r.data(6)
            let path = PathLength(raw: try r.u8())
            let type = TextType(raw: try r.u8())
            let timestamp = try r.u32()
            let extra: Data? = type == .signedPlain ? try r.data(4) : nil
            return .response(.contactMessage(ContactMessage(
                snr: snr, senderPrefix: prefix, pathLength: path, textType: type,
                timestamp: timestamp, signedExtra: extra, text: r.restString())))
        case 0x08, 0x11:
            let v3 = code == 0x11
            try atLeast(v3 ? 11 : 8, data)
            let snr: Double? = v3 ? decodeSNR(try r.i8()) : nil
            if v3 { _ = try r.data(2) }  // reserved
            return .response(.channelMessage(ChannelMessage(
                snr: snr, channel: try r.u8(), pathLength: PathLength(raw: try r.u8()),
                textType: TextType(raw: try r.u8()), timestamp: try r.u32(), text: r.restString())))
        case 0x0A:
            try exactly([1], data)
            return .response(.noMoreMessages)
        case 0x09:
            try exactly([5], data)
            return .response(.currentTime(try r.u32()))
        case 0x17:
            try exactly([9], data)
            return .response(.tuningParams(rxDelay: Double(try r.u32()) / 1000, airtimeFactor: Double(try r.u32()) / 1000))
        case 0x19:
            try exactly([3], data)
            return .response(.autoAddConfig(config: try r.u8(), maxHops: try r.u8()))
        case 0x1C:
            try exactly([1, 48], data)
            if data.count == 1 { return .response(.defaultFloodScope(name: nil, key: nil)) }
            return .response(.defaultFloodScope(name: try r.fixedString(31), key: try r.data(16)))
        case 0x0C:
            try exactly([11], data)
            return .response(.battAndStorage(batteryMillivolts: try r.u16(), storageUsedKB: try r.u32(), storageTotalKB: try r.u32()))
        case 0x18:
            try atLeast(2, data)
            let type = try r.u8()
            if type == 2 {
                try exactly([30], data)
                return .response(.statsPackets(PacketStats(
                    received: try r.u32(), sent: try r.u32(), sentFlood: try r.u32(), sentDirect: try r.u32(),
                    receivedFlood: try r.u32(), receivedDirect: try r.u32(), receiveErrors: try r.u32())))
            }
            guard type == 1 else { throw FrameDecodingError.invalidValue("stats type \(type) not decoded yet") }
            try exactly([14], data)
            return .response(.statsRadio(
                noiseFloor: try r.i16(), lastRSSI: try r.i8(), lastSNR: decodeSNR(try r.i8()),
                txAirSeconds: try r.u32(), rxAirSeconds: try r.u32()))
        case 0x0D:
            try exactly([80, 81, 82], data)
            return .response(.deviceInfo(DeviceInfoFrame(
                firmwareVersion: try r.u8(),
                maxContactsHalf: try r.u8(),
                maxChannels: try r.u8(),
                blePin: try r.u32(),
                buildDate: try r.fixedString(12),
                model: try r.fixedString(40),
                version: try r.fixedString(20),
                clientRepeat: r.remaining > 0 ? try r.u8() : nil,
                pathHashMode: r.remaining > 0 ? try r.u8() : nil
            )))
        case 0x12:
            try exactly([50], data)
            return .response(.channelInfo(index: try r.u8(), name: try r.fixedString(32), secret: try r.data(16)))
        case 0x80, 0x81:
            try exactly([1 + publicKeySize], data)
            let key = try r.data(publicKeySize)
            return .push(code == 0x80 ? .advert(publicKey: key) : .pathUpdated(publicKey: key))
        case 0x8F:
            try exactly([1 + publicKeySize], data)
            return .push(.contactDeleted(publicKey: try r.data(publicKeySize)))
        case 0x90:
            try exactly([1], data)
            return .push(.contactsFull)
        case 0x82:
            try exactly([9], data)
            return .push(.sendConfirmed(ack: try r.u32(), roundTripMilliseconds: try r.u32()))
        case 0x83:
            try exactly([1], data)
            return .push(.messageWaiting)
        case 0x88:
            try atLeast(3, data)
            return .push(.rxLog(snr: decodeSNR(try r.i8()), rssi: try r.i8(), raw: r.rest()))
        case 0x8A:
            return .push(.newAdvert(try readContact(&r, data)))
        case 0x89:
            try atLeast(13, data)
            _ = try r.u8()
            let pathLength = Int(try r.u8())
            let flags = try r.u8()
            let tag = try r.u32()
            let auth = try r.u32()
            let path = try r.data(pathLength)
            let hops = pathLength >> Int(flags & 0x03)
            var snrs: [Double] = []
            for _ in 0..<hops { snrs.append(decodeSNR(try r.i8())) }
            let final = decodeSNR(try r.i8())
            guard r.remaining == 0 else { throw FrameDecodingError.invalidValue("trailing bytes in TRACE_DATA") }
            return .push(.traceData(TraceData(tag: tag, auth: auth, flags: flags, path: path, snrs: snrs, finalSNR: final)))
        case 0x8E:
            try atLeast(5, data)
            return .push(.controlData(
                snr: decodeSNR(try r.i8()), rssi: try r.i8(), pathLength: PathLength(raw: try r.u8()), payload: r.rest()))
        default:
            throw FrameDecodingError.unknownCode(code)
        }
    }

    // MARK: Helpers

    /// SNR travels as int8 = SNR × 4 (spec; MyMesh.cpp:295).
    static func decodeSNR(_ raw: Int8) -> Double { Double(raw) / 4 }
    static func encodeSNR(_ snr: Double) -> Int8 { Int8(clamping: Int((snr * 4).rounded())) }

    private static func writeContact(_ c: ContactFrame, into w: inout ByteWriter) {
        w.padded(c.publicKey, publicKeySize)
        w.u8(c.type.raw)
        w.u8(c.flags)
        w.u8(c.outPathLength.raw)
        w.padded(c.outPath, maxPathSize)
        w.fixedString(c.name, 32)
        w.u32(c.lastAdvertTimestamp)
        w.i32(c.latitude)
        w.i32(c.longitude)
        w.u32(c.lastModified)
    }

    private static func readContact(_ r: inout ByteReader, _ data: Data) throws -> ContactFrame {
        try exactly([contactFrameSize], data)
        let key = try r.data(publicKeySize)
        let type = AdvertType(raw: try r.u8())
        let flags = try r.u8()
        let pathLength = PathLength(raw: try r.u8())
        guard pathLength.byteCount <= maxPathSize else {
            throw FrameDecodingError.invalidValue(String(format: "out path length 0x%02x", pathLength.raw))
        }
        let path = try r.data(maxPathSize).prefix(pathLength.byteCount)
        return ContactFrame(
            publicKey: key, type: type, flags: flags, outPathLength: pathLength, outPath: Data(path),
            name: try r.fixedString(32), lastAdvertTimestamp: try r.u32(),
            latitude: try r.i32(), longitude: try r.i32(), lastModified: try r.u32())
    }

    private static func exactly(_ allowed: [Int], _ data: Data) throws {
        guard allowed.contains(data.count) else {
            throw FrameDecodingError.unexpectedLength(allowed: allowed, actual: data.count)
        }
    }

    private static func atLeast(_ n: Int, _ data: Data) throws {
        guard data.count >= n else { throw FrameDecodingError.tooShort(expected: n, actual: data.count) }
    }
}
