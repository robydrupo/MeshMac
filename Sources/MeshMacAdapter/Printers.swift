import Foundation
import MeshCoreKit
import MeshStore

/// Text projections of the Store, as listed in `Specs/README.md`.
@MainActor
public enum Printers {
    public static func status(_ store: MeshStore) -> [String] {
        [store.connection.text] + (store.contactsFull ? ["Contact list full: new nodes are not being added"] : [])
    }

    /// One Bluetooth name per radio found while scanning, sorted.
    public static func devices(_ store: MeshStore) -> [String] {
        store.devices.sorted()
    }

    /// `name  <name>` / `key  <short hex>` (first 3 bytes of the public key).
    public static func device(_ store: MeshStore) -> [String] {
        guard let device = store.device else { return [] }
        let shortKey = device.publicKey.prefix(3).hexString
        return ["name  \(device.name)", "key  \(shortKey)"]
    }

    /// `<name>  <type>  path <n | unknown>` (route hops), sorted by name.
    public static func contacts(_ store: MeshStore) -> [String] {
        store.contacts
            .sorted { $0.name < $1.name }
            .map { "\($0.name)  \($0.type.rawValue)  path \($0.routeHops.map(String.init) ?? "unknown")" }
    }

    /// `<name>  <type>  SNR <x>`: last advert heard with 0 hops, sorted by that advert's SNR descending.
    public static func neighbours(_ store: MeshStore) -> [String] {
        store.neighbours
            .sorted { ($0.lastAdvertSNR ?? -.infinity) > ($1.lastAdvertSNR ?? -.infinity) }
            .map { "\($0.name)  \($0.type.rawValue)  SNR \($0.lastAdvertSNR.map { String(format: "%.1f", $0) } ?? "?")" }
    }

    /// `<slot>  <name>` in slot order.
    public static func channels(_ store: MeshStore) -> [String] {
        store.channels.map { "\($0.index)  \($0.name)" + (store.channelRegions[$0.index].map { "  region #\($0)" } ?? "") }
    }

    public static func directRepeaters(_ store: MeshStore) -> [String] {
        store.directRepeaters(at: store.now()).map {
            "\($0.label)  \($0.packets) packet\($0.packets == 1 ? "" : "s")  SNR \(String(format: "%.1f", $0.averageSNR))"
        }
    }

    public static func farthest(_ store: MeshStore) -> [String] {
        store.farthest().map { node in
            ["\(node.name)", "\(node.hops) hop\(node.hops == 1 ? "" : "s")", node.kilometres.map { "\($0) km" }, node.kind.rawValue]
                .compactMap { $0 }.joined(separator: "  ")
        }
    }

    public static func discovery(_ store: MeshStore) -> [String] {
        switch store.discoveryStatus(at: store.now()) {
        case nil: []
        case .waiting: ["waiting for answers"]
        case .noAnswers: ["no repeaters answered"]
        case .answers(let found):
            found.map {
                "\($0.label)  they hear me \(String(format: "%.1f", $0.theyHearMe))  I hear them \(String(format: "%.1f", $0.iHearThem))"
            }
        }
    }

    public static func node(_ store: MeshStore, _ name: String) -> [String] {
        guard let contact = store.contacts.first(where: { $0.name == name }) else { return ["(no contact named \(name))"] }
        return store.nodeDetails(contact, at: store.now()).map { "\($0.field)  \($0.value)" }
    }

    /// A contact's saved route, from me outward.
    public static func route(_ store: MeshStore, _ name: String) -> [String] {
        guard let contact = store.contacts.first(where: { $0.name == name }) else { return ["(no contact named \(name))"] }
        guard let view = store.routeView(of: contact) else { return ["(no route)"] }
        return path(view)
    }

    /// `from <sender>`, the hops, `me`; or, for a route of mine, `me`, the hops, `to <contact>`.
    public static func path(_ view: PathView?) -> [String] {
        guard let view else { return ["(no path)"] }
        func line(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: "  ") }
        func position(_ p: (lat: Double, lon: Double)?) -> String? { p.map { String(format: "%.6f, %.6f", $0.lat, $0.lon) } }
        let hops = view.hops.enumerated().map { index, hop in
            let where_ = hop.placed.flatMap { c in c.latitude.flatMap { lat in c.longitude.map { (lat: lat, lon: $0) } } }
            let choice = hop.candidates.count > 1 ? hop.placed.map { "map: \($0.name)?" } : nil
            return line(["\(index + 1)", hop.label, choice, position(where_)])
        }
        let me = line(["me", position(view.myPosition)])
        let other = view.sender.map { line([(view.outward ? "to " : "from ") + $0, position(view.senderPosition)]) }
        return view.outward ? [me] + hops + [other].compactMap { $0 } : [other].compactMap { $0 } + hops + [me]
    }

    public static func pathOfLastMessage(_ store: MeshStore, _ id: ChatID) -> [String] {
        let last = store.chats[id]?.last { if case .incoming = $0.direction { true } else { false } }
        return path(last.flatMap(store.pathView(of:)))
    }

    public static func pathOfPacket(_ store: MeshStore, _ n: Int) -> [String] {
        let packets = store.packets()
        guard n >= 1, n <= packets.count else { return ["(no packet \(n))"] }
        return path(store.pathView(ofPacket: packets[n - 1].id))
    }

    public static func packets(_ store: MeshStore) -> [String] {
        store.packets().map(\.text)
    }

    public static func radioSettings(_ store: MeshStore) -> [String] {
        store.radioSettingsLines().map { [$0.setting, $0.value, $0.advice].filter { !$0.isEmpty }.joined(separator: "  ") }
    }

    public static func radioSetting(_ store: MeshStore, _ name: String) -> [String] {
        radioSettings(store).filter { $0.hasPrefix(name + "  ") }
    }

    public static func regionCheck(_ store: MeshStore, _ name: String) -> [String] {
        let r = store.regionCheck(name)
        return ["\(RegionScope.normalize(name))  \(r.matched) of \(r.total) region-scoped packets heard match"]
    }

    public static func capabilities(_ store: MeshStore) -> [String] {
        let missing = store.capabilities.missing
        return missing.isEmpty ? ["all features available"]
            : missing.map { "\($0.label)  needs firmware \($0.requirement.release) or later" }
    }

    public static func advertStatus(_ store: MeshStore) -> [String] {
        guard let s = store.advertStatus(at: store.now()) else { return [] }
        return ["\(s.mode == .flood ? "flood" : "zero-hop") advert sent  \(s.result)"]
    }

    public static func settingsMessage(_ store: MeshStore) -> [String] {
        store.settingsMessage.map { [$0] } ?? []
    }

    public static func map(_ store: MeshStore) -> [String] {
        let map = store.mapNodes()
        var lines = map.placed.sorted { $0.name < $1.name }.map { node in
            let heard = switch node.hops {
            case nil: "not heard since connecting"
            case 0: "direct"
            case let hops?: "\(hops) hop\(hops == 1 ? "" : "s")"
            }
            let position = String(format: "%.4f,%.4f", node.latitude, node.longitude)
            let age = node.lastHeardSecondsAgo.map { "heard " + Age.text(seconds: $0) }
            return [node.name, node.type.rawValue, position, heard, age].compactMap { $0 }.joined(separator: "  ")
        }
        if map.withoutPosition > 0 { lines.append("\(map.withoutPosition) heard without a position") }
        return lines
    }

    public static func roomLeft(_ store: MeshStore) -> [String] {
        guard let chat = store.openChat else { return [] }
        let room = store.roomLeft(in: chat)
        let n = abs(room)
        return ["\(n) byte\(n == 1 ? "" : "s") \(room >= 0 ? "left" : "too many")"]
    }

    public static func draft(_ store: MeshStore) -> [String] {
        let text = store.openChat.flatMap { store.drafts[$0] }?.trimmingCharacters(in: .whitespaces) ?? ""
        return text.isEmpty ? [] : [text]
    }

    public static func mentionsOfMe(_ store: MeshStore, _ id: ChatID) -> [String] {
        (store.chats[id] ?? []).filter(store.mentionsMe).compactMap { m in
            if case .incoming(let sender) = m.direction { "\(sender): \(m.text)" } else { nil }
        }
    }

    public static func ping(_ store: MeshStore) -> [String] {
        switch store.pingStatus(at: store.now()) {
        case nil: []
        case .cannotPing(let name): ["\(name) can't be pinged: only repeaters and room servers pass a ping on"]
        case .cannotPingRoute(let reason): ["can't ping this route: \(reason)"]
        case .waiting(let name): ["waiting for \(name)" + (store.pingReached(at: store.now()).map { "  reached \($0)" } ?? "")]
        case .noAnswer(let name):
            if let reached = store.pingReached(at: store.now()) {
                ["no answer from \(name)  reached \(reached), lost after that"]
            } else {
                ["no answer from \(name)  lost on the way out or back: the radio can't tell where"]
            }
        case .answered(let name, let roundTrip, let hops):
            ["\(name) answered  round trip \(String(format: "%.1f", roundTrip)) s"]
                + hops.map { "\($0.from) → \($0.to)  SNR \(String(format: "%.1f", $0.snr))" + ($0.weakest ? "  weakest" : "") }
        }
    }

    public static func weakLink(_ store: MeshStore) -> [String] {
        let (report, nothing) = store.weakLinkReport(at: store.now())
        if let nothing { return ["nothing to find: \(nothing)"] }
        guard let report else { return [] }
        var lines = report.pieces.map { piece in
            switch piece.state {
            case .waiting: "\(piece.name)  waiting"
            case .answered(let snr): "\(piece.name)  answered  lowest SNR \(String(format: "%.1f", snr))"
            case .noAnswer: "\(piece.name)  no answer"
            }
        }
        switch report.verdict {
        case .between(let a, let b)?: lines.append("weak link  between \(a) and \(b)")
        case .lastOrOneOff(let a, let b)?: lines.append("weak link  between \(a) and \(b), or a one-off loss: every shorter piece answered")
        case nil: break
        }
        return lines
    }

    public static func pingProgress(_ store: MeshStore) -> [String] {
        store.pingProgress(at: store.now()).map { hop in
            let state = switch hop.state {
            case .snr(let snr): "SNR \(String(format: "%.1f", snr))"
            case .notHeard: "not heard"
            }
            return "\(hop.from) → \(hop.to)  \(state)"
        }
    }

    public static func pingHistory(_ store: MeshStore) -> [String] {
        store.pingHistory(at: store.now()).map { result in
            result.lowestSNR.map { "\(result.target)  answered  lowest SNR \(String(format: "%.1f", $0))" } ?? "\(result.target)  no answer"
        }
    }

    static func noiseLine(_ store: MeshStore, _ dBm: Int) -> String {
        let reading = NoiseReading(reported: dBm, model: store.device?.model)
        if let antenna = reading.atAntenna {
            return "noise floor  \(dBm) dBm reported  \(antenna) dBm at the antenna  \(reading.rating.rawValue)"
        }
        return "noise floor  \(dBm) dBm  \(reading.rating.rawValue)"
    }

    public static func spotFinder(_ store: MeshStore) -> [String] {
        let r = store.spotFinderReport(at: store.now())
        let noise = r.noiseFloor.map { noiseLine(store, $0) } ?? "noise floor  measuring…"
        let best = r.best.map {
            "best repeater  \($0.label)  SNR \(String(format: "%.1f", $0.snr))  margin \(String(format: "%.1f", r.margin ?? 0)) dB"
        } ?? "best repeater  none heard"
        var packets = "packets  \(r.received) received  \(r.errors) with errors"
        if r.received + r.errors > 0 { packets += String(format: " (%.1f%%)", Double(r.errors) / Double(r.received + r.errors) * 100) }
        return [noise, best, "repeaters heard  \(r.repeatersHeard) in the last 5 min", packets]
    }

    public static func airtime(_ store: MeshStore) -> [String] {
        guard let r = store.airtimeReport() else { return ["measuring…"] }
        var mine = "my airtime  \(r.myAirSeconds) s in the last \(r.minutes) min  \(String(format: "%.1f", r.myPercent))%"
        if let limit = r.limitPercent { mine += "  (limit \(Int(limit))%)" }
        var lines = [mine, "channel busy  \(String(format: "%.1f", r.channelBusyPercent))%", noiseLine(store, r.noiseFloor)]
        if let limit = r.limitPercent, r.myPercent > limit {
            lines.append("warning  over the \(Int(limit))% duty-cycle limit for 869.4-869.65 MHz")
        }
        return lines
    }

    public static func activity(_ store: MeshStore) -> [String] {
        store.activity(at: store.now()).map { "\($0.label)  \($0.count)" }
    }

    /// `<chat>  <count>` for chats with unread messages: channels in slot order, then contacts by name.
    /// `<contact>[  <n> unread]`, newest conversation first.
    public static func directMessages(_ store: MeshStore) -> [String] {
        store.directConversations.map { name in
            store.unread[.contact(name)].map { "\(name)  \($0) unread" } ?? name
        }
    }

    public static func unread(_ store: MeshStore) -> [String] {
        store.unread.sorted { a, b in
            switch (a.key, b.key) {
            case (.channel(let x), .channel(let y)): x < y
            case (.channel, .contact): true
            case (.contact, .channel): false
            case (.contact(let x), .contact(let y)): x < y
            }
        }.map { chat, count in
            switch chat {
            case .channel(0): "public channel  \(count)"
            case .channel(let index): "channel \(store.channels.first { $0.index == index }?.name ?? String(index))  \(count)"
            case .contact(let name): "\(name)  \(count)"
            }
        }
    }

    /// Every copy heard of the last incoming message, grouped by the repeater heard directly.
    public static func messageCopies(_ store: MeshStore, _ id: ChatID) -> [String] {
        guard let last = store.chats[id]?.last(where: { if case .incoming = $0.direction { true } else { false } })
        else { return [] }
        var lines: [String] = []
        for group in store.copyGroups(of: last) {
            guard let hop = group.lastHop else {
                lines += group.copies.map { String(format: "direct from sender  SNR %.1f", $0.snr) }
                continue
            }
            let count = group.copies.count
            lines.append("\(store.repeaterLabel(hop))  \(count) cop\(count == 1 ? "y" : "ies")")
            lines += group.copies.map { "  \(store.pathLabel($0.path))  " + String(format: "SNR %.1f", $0.snr) }
        }
        return lines
    }

    /// `<sender>: <text>  <details>` for each incoming message.
    public static func messageDetails(_ store: MeshStore, _ id: ChatID) -> [String] {
        (store.chats[id] ?? []).compactMap { message in
            guard case .incoming(let sender) = message.direction else { return nil }
            return "\(sender): \(message.text)  \(store.detailsText(of: message) ?? "")"
        }
    }

    /// `heard  <n> packets in the last 10 min`, `last  <age>  SNR <x>` or `last  never`, then `warning  …` lines.
    public static func reception(_ store: MeshStore) -> [String] {
        let reception = store.reception(at: store.now())
        let last = reception.lastPacket.map { "last  \(Age.text(seconds: $0.secondsAgo))  SNR \(String(format: "%.1f", $0.snr))" }
            ?? "last  never"
        return ["heard  \(reception.recentPackets) packets in the last \(Int(Reception.window / 60)) min", last]
            + reception.warnings.map { "warning  \($0)" }
    }

    /// `<name>  <age>`: when the radio last heard each contact, sorted by name.
    public static func lastHeard(_ store: MeshStore) -> [String] {
        let date = store.now()
        return store.contacts.sorted { $0.name < $1.name }.map { contact in
            "\(contact.name)  \(store.lastHeardAge(of: contact, at: date).map(Age.text) ?? "never")"
        }
    }

    /// `<direction>  <hex>  <meaning>` for frames logged from id `since` on.
    public static func frameLog(_ store: MeshStore, since: Int) -> [String] {
        store.frameLog.filter { $0.id >= since }.map { "\($0.direction.rawValue)  \($0.hex)  \($0.meaning)" }
    }

    /// `> <text>  [status]` for mine, `< <sender>: <text>` for others.
    public static func chat(_ store: MeshStore, _ id: ChatID) -> [String] {
        let date = store.now()
        return (store.chats[id] ?? []).map { chatLine(store, $0, at: date) }
    }

    /// `<time>  <chat line>`, times in UTC (scenarios must not depend on the machine's time zone).
    public static func messageTimes(_ store: MeshStore, _ id: ChatID) -> [String] {
        let date = store.now()
        return (store.chats[id] ?? []).map { message in
            let time = message.sentAt.map {
                MessageTime.text($0, now: date, timeZone: TimeZone(identifier: "UTC")!, locale: Locale(identifier: "en_US_POSIX"))
            } ?? "?"
            return "\(time)  \(chatLine(store, message, at: date))"
        }
    }

    /// Each message without status, followed by its reactions grouped by emoji in order of arrival.
    public static func reactions(_ store: MeshStore, _ id: ChatID) -> [String] {
        let date = store.now()
        return (store.chats[id] ?? []).map { message in
            if message.pendingReaction != nil { return chatLine(store, message, at: date) }
            let line = switch message.direction {
            case .outgoing: "> \(message.text)"
            case .incoming(let sender): "< \(sender): \(message.text)"
            }
            var groups: [(emoji: String, names: [String])] = []
            for reaction in message.reactions {
                let name = reaction.sender ?? "me"
                if let index = groups.firstIndex(where: { $0.emoji == reaction.emoji }) {
                    groups[index].names.append(name)
                } else {
                    groups.append((reaction.emoji, [name]))
                }
            }
            if groups.isEmpty { return line }
            return line + "  " + groups.map { "\($0.emoji) \($0.names.joined(separator: ", "))" }.joined(separator: " · ")
        }
    }

    /// The open chat's "new messages" mark: its first message and how many were new.
    public static func newMessages(_ store: MeshStore, _ id: ChatID) -> [String] {
        guard let mark = store.newMessages, mark.chat == id,
              let first = store.chats[id]?.first(where: { $0.id == mark.firstMessage })
        else { return [] }
        return ["first  " + chatLine(store, first, at: store.now()), "\(mark.count) new"]
    }

    /// `attempt <n>` once a direct message was resent.
    private static func attemptNote(_ message: ChatMessage) -> [String] {
        message.attempts > 1 ? ["attempt \(message.attempts)"] : []
    }

    /// What follows "sent": not confirmed (direct messages), or repeats heard (channel messages).
    private static func sentNotes(_ store: MeshStore, _ message: ChatMessage, at date: Date) -> [String] {
        if let missing = store.notConfirmed(message, at: date) {
            return ["not confirmed"] + (missing.repliedAfter.map { ["\($0) replied after it"] } ?? [])
        }
        return switch store.repeatStatus(of: message, at: date) {
        case nil, .waiting: []
        case .noneHeard: ["no repeat heard here"]
        case .repeatedBy(let labels): ["repeated by \(labels.joined(separator: ", "))"]
        }
    }

    private static func chatLine(_ store: MeshStore, _ message: ChatMessage, at date: Date) -> String {
            if let parsed = message.pendingReaction, case .incoming(let sender) = message.direction {
                let about = parsed.to.map { "a message from \($0)" } ?? "a message"
                return "< \(sender) reacted \(parsed.emoji) to \(about) that is not here"
            }
            return switch message.direction {
            case .outgoing(.sent):
                "> \(message.text)  [" + (["sent"] + attemptNote(message) + sentNotes(store, message, at: date)).joined(separator: ", ") + "]"
            case .outgoing(.delivered): "> \(message.text)  [delivered]"
            case .outgoing(.sending): "> \(message.text)  [sending…]"
            case .outgoing(.unconfirmed(let reason)):
                if case .repeatedBy(let labels) = store.repeatStatus(of: message, at: date) {
                    "> \(message.text)  [repeated by \(labels.joined(separator: ", ")), not confirmed by my radio]"
                } else {
                    "> \(message.text)  [not confirmed: \(reason)]"
                }
            case .outgoing(.notSent(let reason)): "> \(message.text)  [not sent: \(reason)]"
            case .incoming(let sender): "< \(sender): \(message.text)"
            }
    }

    /// What the last opened link would add, then its warnings; or why it cannot be used.
    static func linkOffer(_ store: MeshStore) -> [String] {
        guard let offer = store.linkOffer else { return [] }
        if let problem = offer.problem { return [problem] }
        let head: String = switch offer.action {
        case .joinChannel(let name, _): "join channel  \(name)"
        case .addContact(let name, _, let type): "add contact  \(name)  \(type.rawValue)"
        case nil: ""
        }
        return [head] + offer.warnings.map { "warning  \($0)" }
    }
}
