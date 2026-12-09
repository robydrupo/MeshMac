import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Ping

    public static let pingHistoryLength = 5

    /// The trace path to ping `contact`: its route out, itself, and the route back (Mesh.cpp:41-64).
    private func pingPath(_ contact: Contact) -> (ids: [Data], names: [String]) {
        let size = contact.routeHashSize
        let route = contact.routeHops.map { hops in
            stride(from: 0, to: min(hops * size, contact.routePath.count), by: size).map { contact.routePath.dropFirst($0).prefix(size) }
        } ?? []
        let target = contact.publicKey.prefix(route.isEmpty ? 1 : size)
        let ids = route + [target] + route.reversed()
        let names = route.map(pathLabel) + [contact.name] + route.reversed().map(pathLabel)
        return (ids, names)
    }

    /// How many packets a ping of `contact` puts on air: mine plus one per hop of the trace path.
    public func pingTransmissions(_ contact: Contact) -> Int { pingPath(contact).ids.count + 1 }

    /// Pings a repeater or room server with a trace. Transmits: the UI asks for confirmation first.
    public func ping(_ name: String) {
        guard let contact = contacts.first(where: { $0.name == name }) else { return }
        guard contact.type.relays else {
            startPing(target: name, names: [], ids: [], refusal: .cannotPing(name))
            return
        }
        let (ids, names) = pingPath(contact)
        startPing(target: name, names: names, ids: ids, refusal: nil)
    }

    /// The route to ping for a message: the repeaters it came through, from the one I heard outward, and back.
    /// The sender is left out: companions do not pass a ping on. Nil with the reason when there is no route.
    public func pingRoute(of message: ChatMessage) -> (ids: [Data], names: [String], target: String)? {
        guard let view = pathView(of: message), let farthest = view.hops.first else { return nil }
        let out = Array(view.hops.reversed())
        let route = out + out.dropLast().reversed()
        return (route.map(\.id), route.map(\.label), farthest.label)
    }

    /// What a route can be picked from: repeaters and room servers, those heard directly first (a route should start
    /// with one), then by name.
    public var pingRouteChoices: [(name: String, heardDirectly: Bool)] { pingRouteChoices(matching: "") }

    /// The route choices whose name contains `text` (ignoring case and accents), in the same order.
    public func pingRouteChoices(matching text: String) -> [(name: String, heardDirectly: Bool)] {
        contacts.filter { $0.type.relays && Self.name($0.name, matches: text) }
            .map { (name: $0.name, heardDirectly: $0.routeHops == 0 || $0.isNeighbour) }
            .sorted { $0.heardDirectly != $1.heardDirectly ? $0.heardDirectly : $0.name < $1.name }
    }

    /// Pings through the repeaters the user picked, in order, and back the same way, with 4-byte IDs (their keys
    /// are known). Transmits: the UI asks for confirmation first.
    public func pingRoute(_ names: [String]) {
        var picked: [Contact] = []
        for (i, name) in names.enumerated() {
            guard let contact = contacts.first(where: { $0.name == name }) else {
                return startPing(target: "", names: [], ids: [], refusal: .cannotPingRoute("\(name) is not a contact"))
            }
            guard contact.type.relays else {
                let kind = contact.type == .sensor ? "a sensor" : "a companion"
                return startPing(target: "", names: [], ids: [], refusal: .cannotPingRoute(
                    "\(name) is \(kind): only repeaters and room servers pass a ping on"))
            }
            if i > 0, names[i - 1] == name {
                return startPing(target: "", names: [], ids: [], refusal: .cannotPingRoute(
                    "\(name) twice in a row: a repeater does not pass on a packet it has already passed on"))
            }
            picked.append(contact)
        }
        guard let last = picked.last else { return }
        let route = picked + picked.dropLast().reversed()
        startPing(target: last.name, names: route.map(\.name), ids: route.map { $0.publicKey.prefix(4) }, refusal: nil)
    }

    /// Pings the path of `message` (see `pingRoute`). Transmits: the UI asks for confirmation first.
    public func pingPath(of message: ChatMessage) {
        guard let route = pingRoute(of: message) else {
            let reason = message.details?.hops == 0
                ? "the message came straight from the sender, through no repeater"
                : "its path was not heard"
            startPing(target: "", names: [], ids: [], refusal: .cannotPingRoute(reason))
            return
        }
        startPing(target: route.target, names: route.names, ids: route.ids, refusal: nil)
    }

    private func startPing(target: String, names: [String], ids: [Data], refusal: PingStatus?) {
        if refusal == nil, !connection.isConnected { return }
        if let finished = currentPingResult(at: now()) {
            earlierPings.insert(finished, at: 0)
            earlierPings = Array(earlierPings.prefix(Self.pingHistoryLength - 1))
        }
        let tag = refusal == nil ? UInt32.random(in: 1...UInt32.max) : 0
        ping = (target, names, ids, tag, now(), nil, nil, nil, refusal)
        weakLink = nil
        weakLinkRefusal = nil
        pingOverheard = []
        pingNoAnswerLogged = false
        guard refusal == nil else { return }
        let trace = Self.tracePath(ids)
        Diagnostics.app.notice("ping: sent, \(ids.count, privacy: .public) hops to pass on, \(trace.size, privacy: .public)-byte IDs")
        run { store in
            let timeout = try await store.client.sendTracePath(tag: tag, path: trace.path, hashSize: trace.size)
            if store.ping?.tag == tag { store.ping?.timeout = TimeInterval(timeout) / 1000 }
        }
    }

    /// A trace carries IDs of 1, 2 or 4 bytes only (flags & 3, Mesh.cpp:50): longer IDs are cut to the largest of
    /// those that fits, e.g. a 3-byte mesh's IDs to 2 bytes. A repeater matches any prefix of its key.
    static func tracePath(_ ids: [Data]) -> (path: Data, size: Int) {
        let shortest = ids.map(\.count).min() ?? 1
        let size = shortest >= 4 ? 4 : shortest >= 2 ? 2 : 1
        return (ids.reduce(Data()) { $0 + $1.prefix(size) }, size)
    }


    /// Logs once that the current ping got no answer, and how far an overheard copy said it got (counts only).
    func logPingNoAnswer() {
        guard !pingNoAnswerLogged, let ping, case .noAnswer = pingStatus(at: now()) else { return }
        pingNoAnswerLogged = true
        Diagnostics.app.notice("ping: no answer after \(self.now().timeIntervalSince(ping.sentAt), format: .fixed(precision: 0), privacy: .public) s; last copy overheard: passed on by \(self.pingOverheard.count, privacy: .public) of \(ping.ids.count, privacy: .public)")
    }

    func traceArrived(_ trace: TraceData) {
        if weakLink?.current?.tag == trace.tag { weakLinkPieceAnswered(trace); return }
        guard let sentAt = ping?.sentAt, ping?.tag == trace.tag, ping?.answer == nil else { return }
        ping?.answer = trace
        ping?.answeredAt = now()
        Diagnostics.app.notice("ping: answered after \(self.now().timeIntervalSince(sentAt), format: .fixed(precision: 1), privacy: .public) s")
    }

    public func pingStatus(at date: Date) -> PingStatus? {
        guard let ping else { return nil }
        if let refusal = ping.refusal { return refusal }
        if let answer = ping.answer, let at = ping.answeredAt {
            let stops = ["me"] + ping.names + ["me"]
            let snrs = answer.snrs + [answer.finalSNR]
            let weakest = Set(ping.ids).count > 1 ? snrs.indices.min { snrs[$0] < snrs[$1] } : nil
            let hops = zip(zip(stops, stops.dropFirst()), snrs).enumerated().map { i, hop in
                (from: hop.0.0, to: hop.0.1, snr: hop.1, weakest: i == weakest)
            }
            return .answered(ping.target, roundTrip: at.timeIntervalSince(ping.sentAt), hops: hops)
        }
        if let timeout = ping.timeout, date.timeIntervalSince(ping.sentAt) > timeout { return .noAnswer(ping.target) }
        return .waiting(ping.target)
    }

    /// True while the last ping waits for its answer (the UI does not start another meanwhile).
    public func isPingWaiting(at date: Date) -> Bool {
        if case .waiting = pingStatus(at: date) { true } else { false }
    }

    /// The last finished pings, newest first (at most `pingHistoryLength`).
    public func pingHistory(at date: Date) -> [PingResult] {
        Array(((currentPingResult(at: date).map { [$0] } ?? []) + earlierPings).prefix(Self.pingHistoryLength))
    }

    private func currentPingResult(at date: Date) -> PingResult? {
        switch pingStatus(at: date) {
        case .answered(let name, _, let hops): PingResult(target: name, lowestSNR: hops.map(\.snr).min())
        case .noAnswer(let name): PingResult(target: name, lowestSNR: nil)
        default: nil
        }
    }

    // MARK: Ping progress


    /// A trace passed on by a repeater: tag, auth, flags, route in the payload; one SNR per hop so far in the path
    /// (Mesh.cpp:41-64, sendDirect).
    func overheardTrace(_ raw: Data) {
        guard let ping, ping.refusal == nil, ping.answer == nil,
              let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == 0x09,
              packet.routeType == .direct, packet.payload.count >= 4 else { return }
        let tag = packet.payload.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * $1.offset) }
        guard tag == ping.tag, packet.path.count > pingOverheard.count else { return }
        pingOverheard = packet.path.map { Double(Int8(bitPattern: $0)) / 4 }
        Diagnostics.app.notice("ping: copy overheard, passed on by \(packet.path.count, privacy: .public) of \(ping.ids.count, privacy: .public)")
    }

    public enum HopProgress: Sendable, Equatable {
        case snr(Double)
        case notHeard
    }

    /// The last repeater an overheard copy of the current ping told about, while it waits or after no answer.
    public func pingReached(at date: Date) -> String? {
        guard let ping, !pingOverheard.isEmpty, pingOverheard.count <= ping.names.count else { return nil }
        switch pingStatus(at: date) {
        case .waiting, .noAnswer: return ping.names[pingOverheard.count - 1]
        default: return nil
        }
    }

    /// The route drawing: every hop of the current ping with its SNR, or not heard. Only what is known: the answer,
    /// or after no answer the hops an overheard copy told about. Empty while waiting, and when nothing was heard.
    public func pingProgress(at date: Date) -> [(from: String, to: String, state: HopProgress)] {
        guard let ping, ping.refusal == nil else { return [] }
        let known: [Double]
        switch pingStatus(at: date) {
        case .answered: known = ping.answer.map { $0.snrs + [$0.finalSNR] } ?? []
        case .noAnswer where !pingOverheard.isEmpty: known = pingOverheard
        default: return []
        }
        let stops = ["me"] + ping.names + ["me"]
        return zip(stops, stops.dropFirst()).enumerated().map { i, hop in
            (from: hop.0, to: hop.1, state: i < known.count ? .snr(known[i]) : .notHeard)
        }
    }

    // MARK: Weak link

    struct WeakLinkPiece {
        var tag: UInt32
        var sentAt: Date
        var timeout: TimeInterval?
    }

    /// The route out of the last ping (IDs and names, nearest first): the first half of its out-and-back route.
    private var lastPingRouteOut: (ids: [Data], names: [String]) {
        guard let ping else { return ([], []) }
        let half = (ping.ids.count + 1) / 2
        return (Array(ping.ids.prefix(half)), Array(ping.names.prefix(half)))
    }

    /// Why the weak link of the last ping can't be looked for (nil = it can).
    public func weakLinkUnavailable(at date: Date) -> String? {
        switch pingStatus(at: date) {
        case .noAnswer(let target):
            if lastPingRouteOut.ids.count < 2 {
                return "the ping went through one repeater only, so the weak link is between me and \(target)"
            }
            return nil
        case .answered: return "the last ping answered"
        case .waiting: return "the ping is still waiting for its answer"
        default: return "no ping without an answer"
        }
    }

    /// The most packets finding the weak link can put on air: piece k (1…n-1) sends 2k.
    public func weakLinkMaxTransmissions() -> Int {
        let n = lastPingRouteOut.ids.count
        return n * (n - 1)
    }

    /// Pings shorter pieces of the last ping's route until one gets no answer. Transmits: the UI asks first.
    public func findWeakLink() {
        if let reason = weakLinkUnavailable(at: now()) {
            weakLinkRefusal = reason
            weakLink = nil
            return
        }
        guard connection.isConnected else { return }
        weakLinkRefusal = nil
        let out = lastPingRouteOut
        weakLink = (out.ids, out.names, [], nil)
        sendWeakLinkPiece()
    }


    private func sendWeakLinkPiece() {
        guard let link = weakLink else { return }
        let k = link.answered.count + 1
        let ids = Array(link.ids.prefix(k)) + link.ids.prefix(k - 1).reversed()
        let tag = UInt32.random(in: 1...UInt32.max)
        weakLink?.current = WeakLinkPiece(tag: tag, sentAt: now(), timeout: nil)
        let trace = Self.tracePath(ids)
        run { store in
            let timeout = try await store.client.sendTracePath(tag: tag, path: trace.path, hashSize: trace.size)
            if store.weakLink?.current?.tag == tag { store.weakLink?.current?.timeout = TimeInterval(timeout) / 1000 }
        }
    }

    private func weakLinkPieceAnswered(_ trace: TraceData) {
        guard let link = weakLink else { return }
        weakLink?.answered.append((trace.snrs + [trace.finalSNR]).min() ?? trace.finalSNR)
        weakLink?.current = nil
        // The full route got no answer: pieces 1…n-1 are tried, the last link is what is left.
        if link.answered.count + 1 < link.ids.count - 1 { sendWeakLinkPiece() }
    }

    /// Progress and result of finding the weak link; nil when it was never asked for.
    public func weakLinkReport(at date: Date) -> (report: WeakLinkReport?, nothingToFind: String?) {
        if let reason = weakLinkRefusal { return (nil, reason) }
        guard let link = weakLink else { return (nil, nil) }
        var pieces = link.answered.enumerated().map { (name: link.names[$0.offset], state: WeakLinkReport.PieceState.answered(lowestSNR: $0.element)) }
        var verdict: WeakLinkReport.Verdict?
        if let current = link.current {
            let name = link.names[pieces.count]
            if let timeout = current.timeout, date.timeIntervalSince(current.sentAt) > timeout {
                pieces.append((name, .noAnswer))
                verdict = .between(pieces.count == 1 ? "me" : link.names[pieces.count - 2], name)
            } else {
                pieces.append((name, .waiting))
            }
        } else {
            verdict = .lastOrOneOff(link.names[link.names.count - 2], link.names[link.names.count - 1])
        }
        return (WeakLinkReport(pieces: pieces, verdict: verdict), nil)
    }
}
