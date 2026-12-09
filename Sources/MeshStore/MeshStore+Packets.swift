import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Packets

    static let heardPacketsLimit = 1000

    func rememberPacket(_ raw: Data, snr: Double) {
        heardPackets.append((nextPacketID, now(), snr, raw))
        nextPacketID += 1
        if heardPackets.count > Self.heardPacketsLimit { heardPackets.removeFirst(heardPackets.count - Self.heardPacketsLimit) }
    }

    /// Every packet heard since connecting, decoded (layouts: Packet.h:8-32, Mesh.cpp).
    public func packets() -> [PacketSummary] {
        var seen: [Data: Int] = [:]
        return heardPackets.map { entry in
            guard let packet = try? FrameCodec.decodePacket(entry.raw) else {
                return PacketSummary(id: entry.id, date: entry.date, snr: entry.snr, kind: "undecodable", route: "", details: "\(entry.raw.count) bytes")
            }
            // A copy: same type and payload (how the radio detects duplicates, Mesh.cpp:141).
            let identity = Data([packet.payloadType]) + packet.payload
            seen[identity, default: 0] += 1
            let copies = seen[identity]!
            return PacketSummary(
                id: entry.id, date: entry.date, snr: entry.snr, kind: Self.kindName(packet), route: routeName(packet),
                path: pathText(packet), details: details(packet), copy: copies > 1 ? copies : nil)
        }
    }

    private static func kindName(_ p: MeshPacket) -> String {
        switch p.payloadType {
        case 0x00: "request"
        case 0x01: "response"
        case 0x02: "direct message"
        case 0x03: "ack"
        case 0x04: "advert"
        case 0x05: "channel message"
        case 0x06: "channel data"
        case 0x07: "anonymous request"
        case 0x08: "path"
        case 0x09: "trace"
        case 0x0A: "multipart"
        case 0x0B:
            switch p.payload.first.map({ $0 & 0xF0 }) {
            case 0x80: "discovery request"
            case 0x90: "discovery answer"
            default: "control"
            }
        case 0x0F: "custom"
        default: "type \(p.payloadType)"
        }
    }

    private func routeName(_ p: MeshPacket) -> String {
        switch p.routeType {
        case .flood: "flood"
        case .transportFlood: "scoped flood"
        case .direct: p.pathLength.hops == 0 ? "zero-hop" : "direct"
        case .transportDirect: "scoped direct"
        }
    }

    private func pathText(_ p: MeshPacket) -> String? {
        let hops = p.pathLength.isUnknown ? 0 : p.pathLength.hops
        guard hops > 0 else { return nil }
        // Direct-routed: the path is where it is going (Mesh.cpp:335-340).
        if p.routeType == .direct || p.routeType == .transportDirect { return "\(hops) hop\(hops == 1 ? "" : "s") left" }
        let size = p.pathLength.hashSize
        let ids = stride(from: 0, to: hops * size, by: size).map { p.path.dropFirst($0).prefix(size) }
        return "via " + ids.map(pathLabel).joined(separator: " › ")
    }

    /// A path ID as a name: `?<hex>` unknown, `A or B?` shared.
    func pathLabel(_ id: Data) -> String { PathView.label(names: repeaterCandidates(id).map(\.name), id: id) }

    private func details(_ p: MeshPacket) -> String? {
        let myID = device?.publicKey.first
        switch p.payloadType {
        case MeshPacket.payloadTypeAdvert:
            guard let advert = try? FrameCodec.decodeAdvert(p.payload) else { return nil }
            if let myKey = device?.publicKey, Array(advert.publicKey) == myKey { return "my advert" }
            let name = contacts.first { $0.publicKey == advert.publicKey }?.name
                ?? advert.publicKey.prefix(4).hexString
            return "from \(name)"
        case 0x05, 0x06:
            guard let hash = p.payload.first else { return nil }
            guard let slot = channelSecrets.first(where: { ChannelCrypto.channelHash($0.value) == hash })?.key,
                  let channel = channels.first(where: { $0.index == slot })
            else { return "channel I don't have (ID \(String(format: "%02x", hash)))" }
            let mine = chats[.channel(slot)]?.contains { $0.echo?.payload == p.payload } == true
            return channel.name + (mine ? "  copy of my message" : "")
        case 0x00, 0x01, 0x02, 0x08:
            // dest hash, src hash in clear (Mesh.cpp:133-136).
            guard let dest = p.payload.first else { return nil }
            return dest == myID ? "to me" : "between others"
        case 0x07:
            guard let dest = p.payload.first else { return nil }
            return dest == myID ? "to me" : "to \(pathLabel(Data([dest])))"
        default:
            return nil
        }
    }
}
