import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Node details

    /// `(field, value)` pairs for a contact; values use two spaces between parts. Unknown fields are left out.
    public func nodeDetails(_ contact: Contact, at date: Date) -> [(field: String, value: String)] {
        var lines: [(String, String)] = [("type", contact.type.rawValue)]
        lines.append(("key", contact.publicKey.hexString))
        if let id = contact.publicKey.first {
            let others = contacts.filter { $0.publicKey != contact.publicKey && $0.publicKey.first == id }.map(\.name).sorted()
            lines.append(("ID", String(format: "%02x", id) + (others.isEmpty ? "" : "  shared with " + others.joined(separator: ", "))))
        }
        switch contact.routeHops {
        case nil: lines.append(("route", "unknown"))
        case 0: lines.append(("route", "direct"))
        case let hops?:
            let size = contact.routeHashSize
            let ids = stride(from: 0, to: min(hops * size, contact.routePath.count), by: size)
                .map { contact.routePath.dropFirst($0).prefix(size) }
            lines.append(("route", "\(hops) hop\(hops == 1 ? "" : "s"): " + ids.map(pathLabel).joined(separator: " › ")))
        }
        if let age = lastHeardAge(of: contact, at: date) { lines.append(("last heard", Age.text(seconds: age))) }
        if let hops = contact.lastAdvertHops {
            lines.append(("last advert", "\(hops) hop\(hops == 1 ? "" : "s")" + (contact.lastAdvertSNR.map { String(format: "  SNR %.1f", $0) } ?? "")))
        }
        if let lat = contact.latitude, let lon = contact.longitude {
            var value = String(format: "%.6f, %.6f", lat, lon)
            if let myLat = device?.latitude, let myLon = device?.longitude {
                value += "  \(Int(Self.kilometres(myLat, myLon, lat, lon).rounded())) km away"
            }
            lines.append(("position", value))
        }
        if let heard = directRepeaters(at: date).first(where: { $0.label == contact.name }) {
            lines.append(("heard directly", "\(heard.packets) packet\(heard.packets == 1 ? "" : "s")  SNR \(String(format: "%.1f", heard.averageSNR))"))
        }
        let repeated = chats.values.joined().filter { $0.echo?.firstHops.contains { relayLabel($0) == contact.name } == true }.count
        if repeated > 0 { lines.append(("repeated my messages", "\(repeated)")) }
        if let answer = discovery?.answers.first(where: { contact.publicKey.prefix($0.key.count) == $0.key })?.value {
            lines.append(("discovery", String(format: "they hear me %.1f  I hear them %.1f", answer.heardMe, answer.snr)))
        }
        return lines
    }

    // MARK: Map

    /// Which nodes the map shows.
    public enum MapFilter: String, Sendable, CaseIterable {
        case heardDirectly = "Heard directly"
        case allHeard = "All heard"
        case everything = "Everything the radio knows"
    }


    /// Fewest hops a node was heard at since connecting (adverts by key, messages by name); nil = not heard.
    public func fewestHops(_ contact: Contact) -> Int? {
        let byKey = nearestHops["key:" + contact.publicKey.hexString]?.hops
        let byName = nearestHops["name:" + contact.name]?.hops
        return [byKey, byName, relayHops[contact.publicKey]].compactMap { $0 }.min()
    }

    /// Nodes with a position for the map, and how many pass the filter without one. Memory only.
    public func mapNodes() -> (placed: [MapNode], withoutPosition: Int) {
        var placed: [MapNode] = []
        var withoutPosition = 0
        for contact in contacts {
            let hops = fewestHops(contact)
            switch mapFilter {
            case .heardDirectly where hops != 0: continue
            case .allHeard where hops == nil: continue
            default: break
            }
            guard let latitude = contact.latitude, let longitude = contact.longitude else {
                if hops != nil { withoutPosition += 1 }  // heard, but it does not share a position
                continue
            }
            placed.append(MapNode(
                key: contact.publicKey, name: contact.name, type: contact.type, latitude: latitude, longitude: longitude,
                hops: hops, lastHeardSecondsAgo: contact.lastHeard.map { Int(radioNow) - Int($0) }))
        }
        return (placed, withoutPosition)
    }

    public func farthest() -> [FarNode] {
        var byName: [String: FarNode] = [:]
        for (origin, seen) in nearestHops {
            let contact = seen.key.flatMap { key in contacts.first { $0.publicKey == key } }
                ?? (origin.hasPrefix("name:") ? contacts.first { $0.name == String(origin.dropFirst(5)) } : nil)
            let name = contact?.name ?? (origin.hasPrefix("name:") ? String(origin.dropFirst(5))
                : String(origin.dropFirst(4).prefix(8)))
            var km: Int?
            if let lat = device?.latitude, let lon = device?.longitude, let nodeLat = contact?.latitude, let nodeLon = contact?.longitude {
                km = Int(Self.kilometres(lat, lon, nodeLat, nodeLon).rounded())
            }
            let node = FarNode(name: name, hops: seen.hops, kilometres: km, kind: seen.kind)
            if let known = byName[name], known.hops <= node.hops { continue }
            byName[name] = node
        }
        return Array(byName.values.sorted { ($0.hops, $1.name) > ($1.hops, $0.name) }.prefix(5))
    }

    /// Packets heard in the last 10 minutes, by type, in a fixed order; only non-zero.
    public func activity(at date: Date) -> [(label: String, count: Int)] {
        // PAYLOAD_TYPE_* (Packet.h:19-32).
        func label(_ type: UInt8) -> String {
            switch type {
            case 0x04: "adverts"
            case 0x05: "channel messages"
            case 0x02: "direct messages"
            case 0x03: "acks"
            case 0x00, 0x07: "requests"
            case 0x01: "responses"
            case 0x08: "paths"
            default: "other"
            }
        }
        let order = ["adverts", "channel messages", "direct messages", "acks", "requests", "responses", "paths", "other"]
        var counts: [String: Int] = [:]
        for entry in heardLog where date.timeIntervalSince(entry.date) < Self.activityWindow { counts[label(entry.type), default: 0] += 1 }
        return order.compactMap { name in counts[name].map { (name, $0) } }
    }

    /// Great-circle distance (haversine, Earth radius 6371 km).
    static func kilometres(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let (p1, p2) = (lat1 * .pi / 180, lat2 * .pi / 180)
        let dp = (lat2 - lat1) * .pi / 180, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 6371 * 2 * atan2(a.squareRoot(), (1 - a).squareRoot())
    }
}
