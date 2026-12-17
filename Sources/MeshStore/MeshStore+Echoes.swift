import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Advert echoes


    /// A copy of my own flood advert: my public key in clear (Mesh.cpp:404), reported before the radio drops it.
    func matchAdvertEcho(_ raw: Data) {
        guard lastAdvert?.mode == .flood, let myKey = device?.publicKey,
              let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == MeshPacket.payloadTypeAdvert,
              packet.routeType == .flood || packet.routeType == .transportFlood, packet.pathLength.hops > 0,
              let advert = try? FrameCodec.decodeAdvert(packet.payload), Array(advert.publicKey) == myKey
        else { return }
        lastAdvert?.copies.append((packet.path.prefix(packet.pathLength.hashSize), packet.pathLength.hops))
    }

    /// `<zero-hop|flood> advert sent  <result>`, or nil if no advert was sent since launch.
    /// How long the advert status stays shown: a zero-hop note briefly, a flood result longer.
    public static let zeroHopStatusDuration: TimeInterval = 60
    public static let floodStatusDuration: TimeInterval = 10 * 60

    public func advertStatus(at date: Date) -> (mode: AdvertMode, sentAt: Date, result: String)? {
        guard let advert = lastAdvert else { return nil }
        let shownFor = advert.mode == .flood ? Self.floodStatusDuration : Self.zeroHopStatusDuration
        guard date.timeIntervalSince(advert.sentAt) < shownFor else { return nil }
        guard advert.mode == .flood else {
            return (advert.mode, advert.sentAt, "not repeated by design: use Discover to see who hears you")
        }
        if advert.copies.isEmpty {
            return (advert.mode, advert.sentAt,
                    date.timeIntervalSince(advert.sentAt) >= Echo.wait ? "no repeat heard here" : "listening for repeats…")
        }
        let names = Array(Set(advert.copies.map { relayLabel($0.firstHop) })).sorted()
        let count = advert.copies.count, farthest = advert.copies.map(\.hops).max() ?? 0
        return (advert.mode, advert.sentAt,
                "repeated by \(names.joined(separator: ", "))  \(count) cop\(count == 1 ? "y" : "ies") heard, farthest \(farthest) hop\(farthest == 1 ? "" : "s")")
    }

    // MARK: Echoes

    /// A copy of one of my public messages: same encrypted payload. The radio logs it, then drops it as
    /// already sent (Mesh.cpp:651).
    func matchEcho(_ raw: Data) {
        guard let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == 0x05, packet.pathLength.hops > 0
        else { return }
        for (chat, var messages) in chats {
            guard case .channel = chat,
                  let index = messages.lastIndex(where: { $0.echo?.payload == packet.payload })
            else { continue }
            let firstHop = packet.path.prefix(packet.pathLength.hashSize)
            if !messages[index].echo!.firstHops.contains(firstHop) {
                messages[index].echo!.firstHops.append(firstHop)
                chats[chat] = messages
            }
            return
        }
    }

    /// Who passed on one of my public messages, as of `date`; nil if it is not one of my public messages.
    /// For my direct messages still `sent`: nil while the radio's timeout runs, else not confirmed, with the contact's
    /// name when they wrote after it (a hint only: a reply cannot be tied to one message).
    public func notConfirmed(_ message: ChatMessage, at date: Date) -> NotConfirmed? {
        guard message.direction == .outgoing(.sent), let deadline = message.ackDeadline, date >= deadline else { return nil }
        for (_, messages) in chats {
            guard let index = messages.firstIndex(where: { $0.id == message.id }) else { continue }
            let replier = messages[(index + 1)...].lazy.compactMap { m -> String? in
                if case .incoming(let sender) = m.direction { sender } else { nil }
            }.first
            return NotConfirmed(repliedAfter: replier)
        }
        return NotConfirmed(repliedAfter: nil)
    }

    public func repeatStatus(of message: ChatMessage, at date: Date) -> RepeatStatus? {
        guard let echo = message.echo else { return nil }
        if echo.firstHops.isEmpty {
            return date.timeIntervalSince(echo.sentAt) >= Echo.wait ? .noneHeard : .waiting
        }
        return .repeatedBy(Array(Set(echo.firstHops.map(relayLabel))).sorted())
    }
}
