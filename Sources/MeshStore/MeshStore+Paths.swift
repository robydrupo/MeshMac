import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    /// The repeater a path ID stands for: a name, `A or B?` when several share it, or `an unknown repeater`.
    /// Only repeaters and room servers pass packets on; path entries are key prefixes (Mesh.cpp:349).
    func relayLabel(_ hop: Data) -> String {
        let names = repeaterCandidates(hop).map(\.name)
        return names.isEmpty ? "an unknown repeater" : PathView.label(names: names, id: hop)
    }

    /// Repeaters and room servers whose key starts with this path ID: path entries are key prefixes (Mesh.cpp:349),
    /// and only they pass packets on. None = unknown, several = the ID is shared.
    func repeaterCandidates(_ id: Data) -> [Contact] {
        contacts.filter { $0.type.relays && $0.publicKey.prefix(id.count) == id }
    }

    // MARK: Message details

    func rememberGroupText(_ raw: Data, snr: Double) {
        guard let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == 0x05 else { return }
        recentGroupTexts.append((packet.payload, packet.path, packet.pathLength.hashSize))
        if recentGroupTexts.count > 64 { recentGroupTexts.removeFirst(recentGroupTexts.count - 64) }
        let size = packet.pathLength.hashSize
        let ids = stride(from: 0, to: packet.path.count, by: size).map { Data(packet.path.dropFirst($0).prefix(size)) }
        if groupTextCopies[packet.payload] == nil {
            copyOrder.append(packet.payload)
            if copyOrder.count > Self.copiesKept { groupTextCopies[copyOrder.removeFirst()] = nil }
        }
        groupTextCopies[packet.payload, default: []].append(MessageCopy(path: ids, snr: snr))
    }

    /// A flooded direct message (payload: dest hash, src hash, MAC, ciphertext; Mesh.cpp:488-510).
    func rememberDirectText(_ raw: Data) {
        guard let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == 0x02, packet.payload.count >= 2,
              packet.routeType == .flood || packet.routeType == .transportFlood
        else { return }
        let size = packet.pathLength.hashSize
        let ids = stride(from: 0, to: packet.path.count, by: size).map { Data(packet.path.dropFirst($0).prefix(size)) }
        let payload = Array(packet.payload)
        recentDirectTexts.append((payload[0], payload[1], ids, now()))
        if recentDirectTexts.count > 16 { recentDirectTexts.removeFirst(recentDirectTexts.count - 16) }
    }

    /// For a flooded direct message: the path of the packet heard just before it, matched by header (to me, from the
    /// sender) and hop count; the content is encrypted with a key the app does not have. None if two paths match.
    func path(ofDirectFrom senderKey: Data?, hops: Int) -> [Data] {
        guard hops > 0, let me = device?.publicKey.first, let from = senderKey?.first else { return [] }
        let recent = now().addingTimeInterval(-60)
        let paths = recentDirectTexts.filter { $0.dest == me && $0.src == from && $0.path.count == hops && $0.at >= recent }
            .map(\.path)
        guard let path = paths.first, paths.allSatisfy({ $0 == path }) else { return [] }
        return path
    }

    /// Every copy heard of a channel message, grouped by the repeater my radio heard directly, in the order
    /// first heard. Empty when its packet was not heard (e.g. too long for the radio to pass on to the app).
    public func copyGroups(of message: ChatMessage) -> [MessageCopyGroup] {
        guard let key = message.details?.packetKey, let copies = groupTextCopies[key] else { return [] }
        var groups: [MessageCopyGroup] = []
        for copy in copies {
            if let index = groups.firstIndex(where: { $0.lastHop == copy.path.last }) {
                groups[index].copies.append(copy)
            } else {
                groups.append(MessageCopyGroup(lastHop: copy.path.last, copies: [copy]))
            }
        }
        return groups
    }

    /// The repeaters on a path, sender side first, named as in the chat: `Monte › Rocca`.
    public func pathLabel(_ path: [Data]) -> String {
        path.map(relayLabel).joined(separator: " › ")
    }

    /// The name of a repeater ID, as in the chat.
    public func repeaterLabel(_ id: Data) -> String { relayLabel(id) }

    /// The name of a repeater ID on one short line: a shared ID shows its first name and how many others share it.
    public func shortRepeaterLabel(_ id: Data) -> String {
        PathView.label(names: repeaterCandidates(id).map(\.name), id: id, short: true)
    }

    /// The path of one copy of a message, for the map.
    public func pathView(of message: ChatMessage, copy: MessageCopy) -> PathView? {
        guard !copy.path.isEmpty, case .incoming(let sender) = message.direction else { return nil }
        return pathView(ids: copy.path, sender: sender, senderKey: nil)
    }

    /// For a channel message: the repeater I heard it from, by matching the packet heard before it
    /// (re-encrypting what the radio delivered; nothing new is decrypted).
    func path(of m: ChannelMessage) -> [Data] {
        guard !m.pathLength.isUnknown, m.pathLength.hops > 0, let secret = channelSecrets[m.channel] else { return [] }
        let payload = ChannelCrypto.encrypt(secret: secret, timestamp: m.timestamp, text: m.text)
        guard let packet = recentGroupTexts.last(where: { $0.payload == payload }) else { return [] }
        return stride(from: 0, to: packet.path.count, by: packet.hashSize).map { packet.path.dropFirst($0).prefix(packet.hashSize) }
    }

    // MARK: Paths

    /// The path of a message, if its packet was heard.
    public func pathView(of message: ChatMessage) -> PathView? {
        guard let details = message.details, !details.path.isEmpty, case .incoming(let sender) = message.direction else { return nil }
        return pathView(ids: details.path, sender: sender, senderKey: nil)
    }

    /// The path of a packet from `packets()`.
    public func pathView(ofPacket id: Int) -> PathView? {
        guard let entry = heardPackets.first(where: { $0.id == id }), let packet = try? FrameCodec.decodePacket(entry.raw),
              packet.routeType == .flood || packet.routeType == .transportFlood
        else { return nil }
        let size = packet.pathLength.hashSize
        let ids = stride(from: 0, to: packet.path.count, by: size).map { packet.path.dropFirst($0).prefix(size) }
        var senderKey: Data?
        if packet.payloadType == MeshPacket.payloadTypeAdvert { senderKey = (try? FrameCodec.decodeAdvert(packet.payload))?.publicKey }
        let name = senderKey.flatMap { key in contacts.first { $0.publicKey == key }?.name }
        return pathView(ids: ids, sender: name, senderKey: senderKey)
    }

    /// The route my radio saved for a contact (the one my direct messages follow), my side first. Nil when unknown.
    public func routeView(of contact: Contact) -> PathView? {
        guard let hops = contact.routeHops else { return nil }
        let size = contact.routeHashSize
        let ids = stride(from: 0, to: min(hops * size, contact.routePath.count), by: size)
            .map { contact.routePath.dropFirst($0).prefix(size) }
        return pathView(ids: ids, sender: contact.name, senderKey: contact.publicKey, outward: true)
    }

    private func pathView(ids: [Data], sender: String?, senderKey: Data?, outward: Bool = false) -> PathView {
        let senderContact = contacts.first { c in senderKey.map { c.publicKey == $0 } ?? (c.name == sender) }
        let senderPosition = senderContact.flatMap { c in c.latitude.flatMap { lat in c.longitude.map { (lat, $0) } } }
        let me = device.flatMap { d in d.latitude.flatMap { lat in d.longitude.map { (lat, $0) } } }
        // Shared IDs are placed by proximity, starting from where the route starts.
        var previous = outward ? me : senderPosition
        let hops = ids.map { id -> PathView.Hop in
            let candidates = repeaterCandidates(id)
            let located = candidates.filter { $0.latitude != nil && $0.longitude != nil }
            var placed: Contact?
            if candidates.count == 1 {
                placed = located.first
            } else if let from = previous {
                placed = located.min { Self.kilometres(from.0, from.1, $0.latitude!, $0.longitude!) < Self.kilometres(from.0, from.1, $1.latitude!, $1.longitude!) }
            }
            if let placed, let lat = placed.latitude, let lon = placed.longitude { previous = (lat, lon) }
            return PathView.Hop(id: id, candidates: candidates, placed: placed)
        }
        var view = PathView(sender: sender, senderPosition: senderPosition, hops: hops, myPosition: me)
        view.outward = outward
        return view
    }

    /// `via <repeater> · <n> hop(s) · SNR <x>` (when the packet was heard), `direct from sender · SNR <x>` or `saved route · SNR <x>`.
    public func detailsText(of message: ChatMessage) -> String? {
        guard let details = message.details else { return nil }
        var parts: [String] = []
        switch details.hops {
        case nil: parts.append("saved route")
        case 0: parts.append("direct from sender")
        case let hops?:
            if let hop = details.lastHop { parts.append("via \(relayLabel(hop))") }
            parts.append("\(hops) hop\(hops == 1 ? "" : "s")")
        }
        if let snr = details.snr { parts.append(String(format: "SNR %.1f", snr)) }
        return parts.joined(separator: " · ")
    }
}
