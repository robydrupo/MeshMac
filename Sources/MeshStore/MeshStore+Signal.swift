import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Spot finder

    static let liveInterval: TimeInterval = 3
    static let liveWindow: TimeInterval = 5 * 60

    public func openSpotFinder() {
        guard capabilities.supports(.discoveryAndStats) else { return }
        spotFinderOpen = true
        spotFinderOpenedAt = now()
        packetBaseline = nil
        packetLatest = nil
        pollLive()
    }

    public func closeSpotFinder() {
        spotFinderOpen = false
    }

    private func pollLive() {
        guard connection.isConnected else { return }
        lastLivePoll = now()
        runReading("spot finder") { store in
            let stats = try await store.client.radioStats()
            let packets = try await store.client.packetStats()
            let date = store.now()
            store.liveNoise.append((date, Int(stats.noiseFloor)))
            store.liveNoise.removeAll { date.timeIntervalSince($0.date) > Self.liveWindow }
            if store.packetBaseline == nil { store.packetBaseline = packets }
            store.packetLatest = packets
        }
    }

    public func spotFinderReport(at date: Date) -> SpotFinderReport {
        var latest: [String: (date: Date, snr: Double)] = [:]
        let rowLabel = directRowLabels(since: date.addingTimeInterval(-Self.directWindow))
        for entry in heardLog where date.timeIntervalSince(entry.date) < Self.liveWindow {
            guard let relay = entry.relay else { continue }
            let key = rowLabel(relay)
            if latest[key].map({ $0.date <= entry.date }) ?? true { latest[key] = (entry.date, entry.snr) }
        }
        let best = latest.max { ($0.value.snr, $1.key) < ($1.value.snr, $0.key) }
        let base = packetBaseline, last = packetLatest
        var first: [String: Double] = [:]
        for entry in heardLog where entry.date >= (spotFinderOpenedAt ?? .distantFuture) {
            guard let relay = entry.relay else { continue }
            let key = rowLabel(relay)
            if first[key] == nil { first[key] = entry.snr }
        }
        let all = latest.map { (label: $0.key, snr: $0.value.snr, firstSNR: first[$0.key]) }.sorted { ($0.snr, $1.label) > ($1.snr, $0.label) }
        return SpotFinderReport(
            noiseFloor: liveNoise.last?.dBm, best: best.map { ($0.key, $0.value.snr) }, repeatersHeard: latest.count, repeaters: all,
            received: Int(last?.received ?? 0) - Int(base?.received ?? 0),
            errors: Int(last?.receiveErrors ?? 0) - Int(base?.receiveErrors ?? 0))
    }

    // MARK: Airtime

    static let airtimeWindow: TimeInterval = 60 * 60
    static let airtimeInterval: TimeInterval = 60

    /// Periodic work (the UI calls it every few seconds): reads the radio's counters once a minute.
    public func tick() {
        retryReconnection()
        logPingNoAnswer()
        guard connection.isConnected, capabilities.supports(.discoveryAndStats) else { return }
        if spotFinderOpen, lastLivePoll.map({ now().timeIntervalSince($0) >= Self.liveInterval }) ?? true { pollLive() }
        if let last = airtimeSamples.last, now().timeIntervalSince(last.date) < Self.airtimeInterval { return }
        sampleAirtime()
    }

    private func sampleAirtime() {
        runReading("airtime") { store in
            let stats = try await store.client.radioStats()
            let date = store.now()
            store.airtimeSamples.append((date, stats.txAirSeconds, stats.rxAirSeconds, stats.noiseFloor))
            store.airtimeSamples.removeAll { date.timeIntervalSince($0.date) > Self.airtimeWindow }
        }
    }

    /// Noise floor readings of the last hour, oldest first (one a minute).
    public var noiseHistory: [(date: Date, dBm: Int)] { airtimeSamples.map { ($0.date, Int($0.noise)) } }

    /// nil until two samples a minute apart exist ("measuring").
    public func airtimeReport() -> AirtimeReport? {
        guard let latest = airtimeSamples.last,
              let base = airtimeSamples.first(where: { latest.date.timeIntervalSince($0.date) <= Self.airtimeWindow }),
              latest.date.timeIntervalSince(base.date) >= Self.airtimeInterval
        else { return nil }
        let seconds = latest.date.timeIntervalSince(base.date)
        let tx = Int(latest.tx) - Int(base.tx)
        let rx = Int(latest.rx) - Int(base.rx)
        var limit: Double?
        if let radio = device?.radio {
            // Whole channel inside 869.4-869.65 MHz: centre +- half the bandwidth (ERC 70-03 Annex 1, h1.7).
            let low = Double(radio.frequencyKHz) - Double(radio.bandwidthHz) / 2000
            let high = Double(radio.frequencyKHz) + Double(radio.bandwidthHz) / 2000
            if low >= 869_400, high <= 869_650 { limit = 10 }
        }
        return AirtimeReport(
            minutes: Int((seconds / 60).rounded()), myAirSeconds: tx, myPercent: Double(tx) / seconds * 100,
            channelBusyPercent: Double(rx) / seconds * 100, noiseFloor: Int(latest.noise), limitPercent: limit)
    }

    // MARK: Discovery

    /// Answers arrive within seconds (random delay, simple_repeater MyMesh.cpp:815); after this, "no answers".
    public static let discoveryWait: TimeInterval = 60

    /// Sends one zero-hop discovery request for repeaters. Transmits: the UI asks for confirmation first.
    public func discoverRepeaters() {
        guard connection.isConnected, capabilities.supports(.discoveryAndStats) else { return }
        let tag = UInt32.random(in: 1...UInt32.max)
        discovery = (tag, now(), [:])
        run { store in try await store.client.sendControlData(Discovery.request(tag: tag)) }
    }

    /// Only answers carrying my tag count: the radio passes on every answer it hears.
    func discoveryAnswer(_ payload: Data, snr: Double) {
        guard let answer = Discovery.answer(payload), answer.tag == discovery?.tag else { return }
        discovery?.answers[answer.publicKey] = (answer.heardMe, snr)
        noteRelay(answer.publicKey, hops: 0)  // it heard my request and I heard its answer: direct
    }

    /// A repeater (or room server) seen at `hops` from me, by ID or key prefix; ignored if the prefix matches
    /// several contacts (1-byte IDs are often shared).
    private func noteRelay(_ prefix: Data, hops: Int) {
        let matches = repeaterCandidates(prefix)
        guard matches.count == 1, let key = matches.first?.publicKey else { return }
        relayHops[key] = min(relayHops[key] ?? hops, hops)
    }


    /// nil if no discovery was sent since connecting.
    public func discoveryStatus(at date: Date) -> DiscoveryStatus? {
        guard let discovery else { return nil }
        if discovery.answers.isEmpty {
            return date.timeIntervalSince(discovery.sentAt) >= Self.discoveryWait ? .noAnswers : .waiting
        }
        // An unknown repeater takes the row of the ID it was heard with directly (its key starts with that ID), so
        // "I hear them" and "they hear me" meet on one row; if not heard, the first byte of its key.
        let start = date.addingTimeInterval(-Self.directWindow)
        let heardIDs = unknownRelayIDs(since: start)
        let rowLabel = directRowLabels(since: start)
        return .answers(discovery.answers.map { key, values in
            let heard = heardIDs.filter { key.prefix($0.count) == $0 }.max { $0.count < $1.count }
            let name = contacts.first { $0.publicKey.prefix(key.count) == key }?.name
                ?? heard.map(rowLabel)
                ?? "unknown repeater (ID \(key.prefix(1).hexString))"
            return DiscoveredRepeater(label: name, theyHearMe: values.heardMe, iHearThem: values.snr)
        }.sorted { ($0.theyHearMe, $1.label) > ($1.theyHearMe, $0.label) })
    }

    // MARK: Environment

    static let directWindow: TimeInterval = 60 * 60
    static let activityWindow: TimeInterval = 10 * 60

    func logEnvironment(_ raw: Data, snr: Double) {
        guard let packet = try? FrameCodec.decodePacket(raw) else { return }
        let date = now()
        let hops = packet.pathLength.isUnknown ? 0 : packet.pathLength.hops
        let isFlood = packet.routeType == .flood || packet.routeType == .transportFlood
        // Flood: the last path ID is the repeater I heard (Mesh.cpp:348-349). Direct-routed packets have their
        // path consumed on the way (Mesh.cpp:335-340), so they say nothing about who I heard.
        let relay = isFlood && hops > 0 ? packet.path.suffix(packet.pathLength.hashSize) : nil
        // Every repeater on a flood path: the last one I heard directly, the one before it 1 hop away, and so on.
        if isFlood, hops > 0, !packet.pathLength.isUnknown {
            let size = packet.pathLength.hashSize
            for index in 0..<hops {
                let start = packet.path.startIndex + index * size
                guard start + size <= packet.path.endIndex else { break }
                noteRelay(Data(packet.path[start..<start + size]), hops: hops - 1 - index)
            }
        }
        var advertKey: Data?
        if packet.payloadType == MeshPacket.payloadTypeAdvert, let advert = try? FrameCodec.decodeAdvert(packet.payload) {
            if hops == 0 { advertKey = advert.publicKey }
            noteHops("key:" + advert.publicKey.hexString, hops: hops, kind: .advert, key: advert.publicKey)
        }
        heardLog.append((date, packet.payloadType, snr, relay, advertKey))
        heardLog.removeAll { date.timeIntervalSince($0.date) >= Self.directWindow }
    }

    private func noteHops(_ origin: String, hops: Int, kind: FarNode.Kind, key: Data?) {
        if let known = nearestHops[origin], known.hops <= hops { return }
        nearestHops[origin] = (hops, kind, key)
    }

    /// Repeaters heard directly in the last hour, by packets descending.
    public func directRepeaters(at date: Date) -> [DirectRepeater] {
        var groups: [String: [Double]] = [:]
        let rowLabel = directRowLabels(since: date.addingTimeInterval(-Self.directWindow))
        for entry in heardLog where date.timeIntervalSince(entry.date) < Self.directWindow {
            if let relay = entry.relay {
                groups[rowLabel(relay), default: []].append(entry.snr)
            } else if let key = entry.advertKey,
                      let contact = contacts.first(where: { $0.publicKey == key && $0.type.relays }) {
                groups[contact.name, default: []].append(entry.snr)
            }
        }
        return groups.map { DirectRepeater(label: $0.key, packets: $0.value.count, averageSNR: $0.value.reduce(0, +) / Double($0.value.count)) }
            .sorted { ($0.packets, $1.label) > ($1.packets, $0.label) }
    }

    /// The row label of each repeater ID heard since `start`: its contact's name, or "unknown repeater (ID …)".
    /// Repeaters send IDs of 1, 2 or 3 bytes, so one unknown repeater can be heard under several: a shorter ID joins
    /// the longest one when all the longer unknown IDs heard starting with it are one chain (b5, b564, b564fb).
    private func directRowLabels(since start: Date) -> (Data) -> String {
        let unknown = unknownRelayIDs(since: start)
        return { relay in
            let label = self.relayLabel(relay)
            guard label == "an unknown repeater" else { return label }
            let longer = unknown.filter { $0.count > relay.count && $0.prefix(relay.count) == relay }
            let tips = longer.filter { id in !longer.contains { $0.count > id.count && $0.prefix(id.count) == id } }
            let id = tips.count == 1 ? tips.first! : relay
            return "unknown repeater (ID \(id.hexString))"
        }
    }

    /// IDs of repeaters not in my contacts that passed on packets I heard since `start`.
    private func unknownRelayIDs(since start: Date) -> Set<Data> {
        Set(heardLog.filter { $0.date > start }.compactMap(\.relay).filter { relayLabel($0) == "an unknown repeater" })
    }

    /// Nodes heard since connecting, each at its fewest hops, top 5 by hops.

    // MARK: Reception

    /// The radio's clock now, estimated from the offset measured at connection.
    var radioNow: UInt32 { UInt32(max(0, now().timeIntervalSince1970 + radioClockOffset)) }

    func countPacket(snr: Double) {
        let date = now()
        packetTimes.append(date)
        packetTimes.removeAll { date.timeIntervalSince($0) >= Reception.window }
        lastPacket = (date, snr)
    }

    /// What the radio has been hearing, as of `date`.
    public func reception(at date: Date) -> Reception {
        var warnings: [String] = []
        if let radio = device?.radio {
            let preset = RadioParameters.euUKNarrow
            if radio.frequencyKHz != preset.frequencyKHz {
                warnings.append(String(
                    format: "frequency %.3f MHz, the EU/UK Narrow preset is %.3f MHz",
                    Double(radio.frequencyKHz) / 1000, Double(preset.frequencyKHz) / 1000))
            }
            if radio.bandwidthHz != preset.bandwidthHz {
                warnings.append(String(
                    format: "bandwidth %.1f kHz, the EU/UK Narrow preset is %.1f kHz",
                    Double(radio.bandwidthHz) / 1000, Double(preset.bandwidthHz) / 1000))
            }
            if radio.spreadingFactor != preset.spreadingFactor {
                warnings.append("spreading factor \(radio.spreadingFactor), the EU/UK Narrow preset is \(preset.spreadingFactor)")
            }
        }
        if connection.isConnected, let since = lastPacket?.date ?? connectedAt,
           date.timeIntervalSince(since) >= Reception.silenceWarning {
            let minutes = Int(Reception.silenceWarning / 60)
            warnings.append("nothing heard for \(minutes) min. If others are active, check antenna, frequency, location")
        }
        return Reception(
            recentPackets: packetTimes.filter { date.timeIntervalSince($0) < Reception.window }.count,
            lastPacket: lastPacket.map { (Int(date.timeIntervalSince($0.date)), $0.snr) },
            warnings: warnings)
    }

    /// Seconds since the radio last heard `contact`, as of `date`; nil if unknown.
    public func lastHeardAge(of contact: Contact, at date: Date) -> Int? {
        guard let heard = contact.lastHeard else { return nil }
        let radioDate = date.timeIntervalSince1970 + radioClockOffset
        return max(0, Int(radioDate) - Int(heard))
    }

    func upsert(_ frame: ContactFrame) {
        if let index = contacts.firstIndex(where: { $0.publicKey == frame.publicKey }) {
            contacts[index].update(from: frame)
        } else {
            contacts.append(Contact(frame))
            applyHeardAdvert(to: contacts.count - 1)
        }
    }

    /// Every packet the radio receives is logged (firmware Dispatcher.cpp:199), before the radio
    /// processes it. For adverts this gives the hops travelled and the SNR of the last hop.
    func heard(_ raw: Data, snr: Double) {
        guard let packet = try? FrameCodec.decodePacket(raw), packet.payloadType == MeshPacket.payloadTypeAdvert,
              let advert = try? FrameCodec.decodeAdvert(packet.payload)
        else { return }
        let hops = packet.pathLength.hops
        if let known = heardAdverts[advert.publicKey], known.timestamp == advert.timestamp, known.hops <= hops {
            return  // a repeated copy of an advert already heard with fewer hops
        }
        if let known = heardAdverts[advert.publicKey], known.timestamp > advert.timestamp { return }
        heardAdverts[advert.publicKey] = (advert.timestamp, hops, snr)
        if let index = contacts.firstIndex(where: { $0.publicKey == advert.publicKey }) {
            applyHeardAdvert(to: index)
        }
    }

    private func applyHeardAdvert(to index: Int) {
        guard let heard = heardAdverts[contacts[index].publicKey] else { return }
        contacts[index].lastAdvertHops = heard.hops
        contacts[index].lastAdvertSNR = heard.snr
    }

    func receive(_ response: Response) {
        switch response {
        case .contactMessage(let m):
            // A message refreshes the sender's lastmod on the radio (BaseChatMesh.cpp:240/294).
            if let index = contacts.firstIndex(where: { $0.publicKey.prefix(6) == m.senderPrefix }) {
                contacts[index].lastHeard = radioNow
            }
            let sender = contacts.first { $0.publicKey.prefix(6) == m.senderPrefix }?.name
                ?? m.senderPrefix.hexString
            let hops = m.pathLength.isUnknown ? nil : m.pathLength.hops
            let senderKey = contacts.first { $0.publicKey.prefix(6) == m.senderPrefix }?.publicKey
            let details = MessageDetails(hops: hops, snr: m.snr, path: hops.map { path(ofDirectFrom: senderKey, hops: $0) } ?? [])
            if let hops = details.hops { noteHops("name:" + sender, hops: hops, kind: .message, key: nil) }
            var message = ChatMessage(direction: .incoming(sender: sender), text: m.text, details: details)
            message.sentAt = Date(timeIntervalSince1970: TimeInterval(m.timestamp))
            // Another attempt of a message already here (same sender, timestamp and text): the radio passes every
            // attempt on (BaseChatMesh.cpp:229-265). Show it once.
            let isRepeat = chats[.contact(sender)]?.contains {
                $0.direction == message.direction && $0.sentAt == message.sentAt && $0.text == message.text
            } ?? false
            if isRepeat { return }
            receiveMessage(message, in: .contact(sender))
        case .channelMessage(let m):
            // Channel text is "<sender>: <message>" (firmware BaseChatMesh.cpp:523).
            let parts = m.text.split(separator: ":", maxSplits: 1)
            let (sender, text) = parts.count == 2
                ? (String(parts[0]), parts[1].trimmingCharacters(in: .whitespaces))
                : ("?", m.text)
            let details = MessageDetails(
                hops: m.pathLength.isUnknown ? nil : m.pathLength.hops, snr: m.snr, path: path(of: m),
                packetKey: channelSecrets[m.channel].map { ChannelCrypto.encrypt(secret: $0, timestamp: m.timestamp, text: m.text) })
            if let hops = details.hops { noteHops("name:" + sender, hops: hops, kind: .message, key: nil) }
            var message = ChatMessage(direction: .incoming(sender: sender), text: text, details: details)
            message.sentAt = Date(timeIntervalSince1970: TimeInterval(m.timestamp))
            receiveMessage(message, in: .channel(m.channel))
        default:
            break
        }
    }
}
