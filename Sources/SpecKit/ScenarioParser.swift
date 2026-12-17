import Foundation

/// A problem in a `.scenario` file, with its location.
public struct ParseError: Error, Sendable, Equatable, CustomStringConvertible {
    public var file: String
    public var line: Int
    public var message: String

    public init(file: String, line: Int, message: String) {
        self.file = file
        self.line = line
        self.message = message
    }

    public var description: String { "\(file):\(line): \(message)" }
}

/// Parses the `.scenario` format defined in `Specs/README.md`.
public enum ScenarioParser {
    public static func parse(_ text: String, file: String) throws -> [Scenario] {
        var parser = Parser(file: file)
        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            try parser.consume(raw, line: index + 1)
        }
        return try parser.finish()
    }
}

// MARK: - Line-oriented state machine

private struct Parser {
    enum Block {
        case none
        case radio
        case then(projection: Projection, line: Int, expected: [String])
    }

    let file: String
    var scenarios: [Scenario] = []
    var current: Scenario?
    var block: Block = .none

    init(file: String) { self.file = file }

    func error(_ line: Int, _ message: String) -> ParseError {
        ParseError(file: file, line: line, message: message)
    }

    mutating func consume(_ raw: String, line: Int) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { return }

        let isIndented = raw.first == " " || raw.first == "\t"
        if isIndented {
            try consumeIndented(trimmed, line: line)
        } else {
            closeBlock()
            try consumeKeyword(trimmed, line: line)
        }
    }

    mutating func consumeIndented(_ text: String, line: Int) throws {
        switch block {
        case .none:
            throw error(line, "indented line outside a GIVEN radio or THEN block: \(text)")
        case .radio:
            try parseRadioLine(text, line: line)
        case .then(let projection, let thenLine, var expected):
            expected.append(text)
            block = .then(projection: projection, line: thenLine, expected: expected)
        }
    }

    mutating func consumeKeyword(_ text: String, line: Int) throws {
        let (keyword, rest) = splitFirstWord(text)

        if keyword == "SCENARIO" {
            try finishScenario()
            guard !rest.isEmpty else { throw error(line, "SCENARIO needs a title") }
            current = Scenario(title: rest, file: file, line: line)
            return
        }

        guard current != nil else {
            throw error(line, "\(keyword) before any SCENARIO")
        }

        switch keyword {
        case "TAGS":
            current!.tags += rest.split(separator: " ").map(String.init)
        case "GIVEN":
            try parseGiven(rest, line: line)
        case "WHEN":
            try parseWhen(rest, line: line)
        case "THEN":
            guard let projection = parseProjection(rest) else {
                throw error(line, "unknown projection: THEN \(rest)")
            }
            block = .then(projection: projection, line: line, expected: [])
        default:
            throw error(line, "unknown keyword: \(keyword)")
        }
    }

    mutating func closeBlock() {
        if case .then(let projection, let line, let expected) = block {
            current?.steps.append(Step(line: line, kind: .then(projection, expected: expected)))
        }
        block = .none
    }

    mutating func finishScenario() throws {
        closeBlock()
        guard let scenario = current else { return }
        // Specs/README.md rule 4: every WHEN must be followed by at least one THEN.
        if let last = scenario.steps.last, last.isWhen {
            throw error(last.line, "WHEN is not followed by a THEN")
        }
        scenarios.append(scenario)
        current = nil
    }

    mutating func finish() throws -> [Scenario] {
        try finishScenario()
        return scenarios
    }

    // MARK: GIVEN

    mutating func parseGiven(_ rest: String, line: Int) throws {
        switch rest {
        case "radio":
            if current!.radio != nil { throw error(line, "GIVEN radio repeated") }
            current!.radio = RadioSetup()
            block = .radio
        case "app connected":
            current!.app = .connected
        case "app disconnected":
            current!.app = .disconnected
        default:
            throw error(line, "unknown GIVEN: \(rest)")
        }
    }

    mutating func parseRadioLine(_ text: String, line: Int) throws {
        let tokens = try tokenize(text, line: line)
        guard let head = tokens.first?.text else { return }
        switch head {
        case "device":
            let args = try keyValues(tokens.dropFirst(), allowed: ["name", "key", "freq", "lat", "lon", "model", "firmware"], line: line)
            current!.radio!.device = DeviceSetup(
                name: try required("name", args, line: line),
                key: try required("key", args, line: line),
                frequencyMHz: try args["freq"].map { try double($0, line: line) },
                latitude: try args["lat"].map { try double($0, line: line) },
                longitude: try args["lon"].map { try double($0, line: line) },
                model: args["model"].map { $0.replacingOccurrences(of: "_", with: " ") },
                firmware: try args["firmware"].map { try int($0, line: line) }
            )
        case "contact":
            guard tokens.count >= 2, !tokens[1].text.contains("=") else {
                throw error(line, "contact needs a name")
            }
            let (rest, idSize) = try idSize(tokens.dropFirst(2), line: line)
            let args = try keyValues(rest, allowed: ["type", "path", "lat", "lon", "heard", "key", "via"], line: line)
            let route = try args["via"].map { try via($0, line: line) } ?? []
            if !route.isEmpty, route.count != (Int(args["path"] ?? "") ?? -1) {
                throw error(line, "via= must name as many repeaters as path=")
            }
            current!.radio!.contacts.append(ContactSetup(
                name: tokens[1].text,
                type: try nodeType(required("type", args, line: line), line: line),
                path: try int(required("path", args, line: line), line: line),
                latitude: try args["lat"].map { try double($0, line: line) },
                longitude: try args["lon"].map { try double($0, line: line) },
                heardSecondsAgo: try args["heard"].map { try duration($0, line: line) },
                key: args["key"]
            ))
            current!.radio!.contacts[current!.radio!.contacts.count - 1].via = route
            current!.radio!.contacts[current!.radio!.contacts.count - 1].idSize = idSize
        case "airtime":
            current!.radio!.airtime = try airtime(tokens.dropFirst(), line: line)
        case "packets":
            current!.radio!.packets = try packetCounters(tokens.dropFirst(), line: line)
        case "settings":
            let kv = try keyValues(tokens.dropFirst(), allowed: ["airtime", "share-location", "max-contacts", "max-channels", "region", "replace-oldest"], line: line)
            if let share = kv["share-location"], share != "yes", share != "no" { throw error(line, "share-location must be yes or no") }
            if let replace = kv["replace-oldest"], replace != "yes", replace != "no" { throw error(line, "replace-oldest must be yes or no") }
            current!.radio!.settings = SettingsSetup(
                airtimeFactor: try kv["airtime"].map { try double($0, line: line) },
                shareLocation: kv["share-location"].map { $0 == "yes" },
                maxContacts: try kv["max-contacts"].map { try int($0, line: line) }, region: kv["region"])
            let maxChannels = try kv["max-channels"].map { try int($0, line: line) }
            current!.radio!.settings?.maxChannels = maxChannels
            current!.radio!.settings?.replaceOldest = kv["replace-oldest"].map { $0 == "yes" }
        case "channel":
            let key = tokens.count == 4 ? suffix(tokens[3].text, after: "key=") : nil
            guard tokens.count == 3 || key != nil, let slot = Int(tokens[1].text), slot > 0, !tokens[2].isQuoted else {
                throw error(line, "expected channel <slot 1…> <name> [key=<32 hex>]: \(text)")
            }
            current!.radio!.channels.append(ChannelSetup(slot: slot, name: tokens[2].text, key: key))
        case "misses" where text == "misses the next stats request":
            current!.radio!.missesNextStatsRequest = true
        case "answers" where text == "answers the next stats request late":
            current!.radio!.answersNextStatsRequestLate = true
        case "fails" where text == "fails the first reconnection":
            current!.radio!.failsFirstReconnection = true
        case "drops" where text == "drops the link after the next message":
            current!.radio!.dropsLinkAfterNextMessage = true
        case "drops" where text == "drops the link during the next message":
            current!.radio!.dropsLinkDuringNextMessage = true
        case "send" where text.hasPrefix("send timeout="):
            let value = text.dropFirst("send timeout=".count)
            guard value.hasSuffix("s"), let seconds = Int(value.dropLast()), seconds > 0 else {
                throw error(line, "expected send timeout=<n>s: \(text)")
            }
            current!.radio!.sendTimeoutSeconds = seconds
        case "queued" where text.hasPrefix("queued channel message "):
            let (from, body) = try fromAndText(String(text.dropFirst("queued channel message ".count)), line: line)
            current!.radio!.queuedChannelMessages.append(QueuedMessage(from: from, text: body))
        default:
            throw error(line, "unknown radio state: \(head)")
        }
    }

    // MARK: WHEN

    mutating func parseWhen(_ rest: String, line: Int) throws {
        let (actor, action) = splitFirstWord(rest)
        let kind: Step.Kind
        switch actor {
        case "user": kind = .user(try parseUserAction(action, line: line))
        case "radio": kind = .radio(try parseRadioEvent(action, line: line))
        case "time":
            let amount = suffix(action, after: "passes ")
            if let minutes = amount.flatMap({ suffix($0, before: " min") }).flatMap(Int.init), minutes > 0 {
                kind = .timePasses(seconds: minutes * 60)
            } else if let seconds = amount.flatMap({ suffix($0, before: " s") }).flatMap(Int.init), seconds > 0 {
                kind = .timePasses(seconds: seconds)
            } else {
                throw error(line, "expected WHEN time passes <n> min (or <n> s): WHEN \(rest)")
            }
        default: throw error(line, "WHEN must start with 'user', 'radio' or 'time': WHEN \(rest)")
        }
        current!.steps.append(Step(line: line, kind: kind))
    }

    func parseUserAction(_ text: String, line: Int) throws -> UserAction {
        if text == "disconnects" { return .disconnects }
        if text == "scans" { return .scans }
        if text == "opens neighbours" { return .opensNeighbours }
        if text == "leaves the app" { return .leavesApp }
        if text == "comes back to the app" { return .comesBackToApp }
        if text == "scrolls up" { return .scrollsUp }
        if text == "scrolls to the latest" { return .scrollsToLatest }
        if text == "discovers nearby repeaters" { return .discoversRepeaters }
        if text == "restarts the app" { return .restartsApp }
        if text == "opens spot finder" { return .opensSpotFinder }
        if text == "finds the weak link" { return .findsWeakLink }
        if text == "pings path of last message public channel" { return .pingsPathOfLastMessage(.publicChannel) }
        if let name = suffix(text, after: "pings path of last message channel ") { return .pingsPathOfLastMessage(.channel(name)) }
        if let name = suffix(text, after: "pings path of last message ") { return .pingsPathOfLastMessage(.contact(name)) }
        if let names = suffix(text, after: "pings route ") { return .pingsRoute(try via(names, line: line)) }
        if let name = suffix(text, after: "pings ") { return .pings(name) }
        if let name = suffix(text, after: "replies to ") { return .repliesTo(name) }
        if let args = suffix(text, after: "reacts to ") {
            let tokens = try tokenize(args, line: line)
            guard tokens.count == 4, !tokens[0].isQuoted, tokens[1].isQuoted, tokens[2].text == "with", !tokens[3].isQuoted
            else { throw error(line, "expected reacts to <sender> \"<text>\" with <emoji>: \(text)") }
            return .reactsTo(sender: tokens[0].text, text: tokens[1].text, emoji: tokens[3].text)
        }
        if let name = suffix(text, after: "picks ") { return .picks(name) }
        if text == "sends the draft" { return .sendsDraft }
        if text == "accepts the link" { return .acceptsLink }
        if let args = suffix(text, after: "opens link ") {
            let tokens = try tokenize(args, line: line)
            guard tokens.count == 1, tokens[0].isQuoted else { throw error(line, "expected opens link \"<link>\": \(text)") }
            return .opensLink(tokens[0].text)
        }
        if let args = suffix(text, after: "adds channel ") {
            let parts = args.split(separator: " ").map(String.init)
            if parts.count == 2, let key = suffix(parts[1], after: "key=") { return .addsChannel(name: parts[0], key: key) }
            guard parts.count == 1 else { throw error(line, "expected adds channel #<name> or <name> key=<hex>: \(text)") }
            return .addsChannel(name: parts[0], key: nil)
        }
        if let name = suffix(text, after: "creates channel ") { return .createsChannel(name) }
        if let name = suffix(text, after: "removes channel ") { return .removesChannel(name) }
        if let rest = suffix(text, after: "sets channel region ") {
            // The region is the last word: channel names may contain spaces.
            guard let space = rest.lastIndex(of: " ") else { throw error(line, "expected sets channel region <channel> #<region>|none: \(text)") }
            let channel = String(rest[..<space]), region = String(rest[rest.index(after: space)...])
            guard region == "none" || region.hasPrefix("#") else { throw error(line, "a region is #<name> or none: \(region)") }
            return .setsChannelRegion(channel: channel, region: region == "none" ? nil : region)
        }
        if let filter = suffix(text, after: "filters the map to ") {
            guard ["heard directly", "all heard", "everything"].contains(filter) else {
                throw error(line, "map filter must be heard directly, all heard or everything: \(filter)")
            }
            return .filtersMap(filter)
        }
        if text == "opens radio settings" { return .opensRadioSettings }
        if let list = suffix(text, after: "applies together ") {
            return .appliesTogether(try list.split(separator: ";").map {
                try settingChange($0.trimmingCharacters(in: .whitespaces), line: line)
            })
        }
        if let change = suffix(text, after: "applies ") { return .applies(try settingChange(change, line: line)) }
        if let typed = suffix(text, after: "types ") {
            if let count = typed.hasSuffix(" characters") ? Int(typed.dropLast(" characters".count)) : nil, count > 0 {
                return .types(String(repeating: "a", count: count))
            }
            return .types(try quoted(typed, line: line))
        }
        if text == "closes spot finder" { return .closesSpotFinder }
        if let name = suffix(text, after: "closes conversation "), !name.isEmpty { return .closesConversation(name) }
        for (prefix, make) in [("keeps history of ", UserAction.keepsHistory), ("deletes history of ", UserAction.deletesHistory)] {
            guard let target = suffix(text, after: prefix) else { continue }
            if target == "public channel" { return make(.publicChannel) }
            if let name = suffix(target, after: "channel ") { return make(.channel(name)) }
            return make(.contact(target))
        }
        if text == "opens chat public channel" { return .opensChat(.publicChannel) }
        if let name = suffix(text, after: "opens chat channel ") { return .opensChat(.channel(name)) }
        if let name = suffix(text, after: "opens chat ") { return .opensChat(.contact(name)) }
        if let name = suffix(text, after: "connects ") { return .connects(name) }
        if let kind = suffix(text, after: "sends advert ") {
            guard let advert = AdvertKind(rawValue: kind) else {
                throw error(line, "advert must be zero-hop or flood: \(kind)")
            }
            return .sendsAdvert(advert)
        }
        if let message = suffix(text, after: "resends ") {
            return .resends(try quoted(message, line: line))
        }
        if let message = suffix(text, after: "sends ") {
            return .sends(try quoted(message, line: line))
        }
        throw error(line, "unknown user action: \(text)")
    }

    func parseRadioEvent(_ text: String, line: Int) throws -> RadioEvent {
        if text == "disconnects" { return .disconnects }
        if text == "drops the link" { return .dropsLink }
        if let name = suffix(text, after: "removes contact ") { return .removesContact(name) }
        if let name = suffix(text, after: "visible ") { return .visible(name) }
        if let rest = suffix(text, after: "delivery ack for attempt ") {
            let parts = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let attempt = Int(parts[0]), attempt >= 1 else {
                throw error(line, "expected delivery ack for attempt <n> <text>: \(text)")
            }
            return .deliveryAck(parts[1], attempt: attempt)
        }
        if let message = suffix(text, after: "delivery ack ") { return .deliveryAck(message) }
        if let args = suffix(text, after: "hears my advert ") {
            let kv = try keyValues(try tokenize(args, line: line)[...], allowed: ["via"], line: line)
            return .hearsMyAdvert(via: try via(required("via", kv, line: line), line: line))
        }
        if let args = suffix(text, after: "hears my message ") {
            let tokens = try tokenize(args, line: line)
            guard tokens.count == 2, tokens[0].isQuoted else {
                throw error(line, "expected hears my message \"<text>\" via=<repeater>[,…]: \(text)")
            }
            let kv = try keyValues(tokens.dropFirst(), allowed: ["via"], line: line)
            return .hearsMyMessage(text: tokens[0].text, via: try via(required("via", kv, line: line), line: line))
        }
        if let args = suffix(text, after: "hears public message ") {
            let tokens = try tokenize(args, line: line)
            guard tokens.count >= 2, !tokens[0].isQuoted, let from = suffix(tokens[0].text, after: "from="),
                  tokens[1].isQuoted
            else { throw error(line, "expected hears public message from=<name> \"<text>\" via=…: \(text)") }
            let (rest, idSize) = try idSize(tokens.dropFirst(2), line: line)
            let kv = try keyValues(rest, allowed: ["via", "snr", "channel", "scoped", "region"], line: line)
            if let scoped = kv["scoped"], scoped != "yes" { throw error(line, "scoped= must be yes: \(scoped)") }
            return .hearsPublicMessage(
                from: from, text: tokens[1].text, via: try kv["via"].map { try via($0, line: line) } ?? [],
                snr: try kv["snr"].map { try double($0, line: line) }, channel: kv["channel"], scoped: kv["scoped"] == "yes",
                region: kv["region"], idSize: idSize)
        }
        for (prefix, mine) in [("discovery answer ", true), ("overhears discovery answer ", false)] {
            guard let args = suffix(text, after: prefix) else { continue }
            let kv = try keyValues(try tokenize(args, line: line)[...], allowed: ["from", "heard-me", "snr"], line: line)
            return .discoveryAnswer(
                from: try required("from", kv, line: line),
                heardMe: try double(required("heard-me", kv, line: line), line: line),
                snr: try double(required("snr", kv, line: line), line: line), mine: mine)
        }
        for (prefix, mine) in [("hears my ping ", true), ("hears someone else's ping ", false)] {
            guard let args = suffix(text, after: prefix) else { continue }
            let kv = try keyValues(try tokenize(args, line: line)[...], allowed: ["snr"], line: line)
            let values = try required("snr", kv, line: line).split(separator: ",").map { try double(String($0), line: line) }
            return .hearsPing(snrs: values, mine: mine)
        }
        if let args = suffix(text, after: "ping answer ") {
            let kv = try keyValues(try tokenize(args, line: line)[...], allowed: ["snr"], line: line)
            let values = try required("snr", kv, line: line).split(separator: ",").map { try double(String($0), line: line) }
            guard values.count >= 2 else { throw error(line, "ping answer needs at least two SNRs (one hop, then mine)") }
            return .pingAnswer(values)
        }
        if let args = suffix(text, after: "packets ") {
            return .packets(try packetCounters(try tokenize(args, line: line)[...], line: line))
        }
        if let args = suffix(text, after: "airtime ") {
            return .airtime(try airtime(try tokenize(args, line: line)[...], line: line))
        }
        if let args = suffix(text, after: "hears packet ") {
            let kv = try keyValues(try tokenize(args, line: line)[...], allowed: ["snr", "to"], line: line)
            if let to = kv["to"], to != "me" { throw error(line, "to= must be me: \(to)") }
            return .hearsPacket(snr: try double(required("snr", kv, line: line), line: line), toMe: kv["to"] == "me")
        }
        if let name = suffix(text, after: "replaces contact "), !name.isEmpty { return .replacesContact(name) }
        if text == "reports the contact list is full" { return .reportsContactsFull }
        if let args = suffix(text, after: "path learned ") {
            let tokens = try tokenize(args, line: line)
            guard let name = tokens.first?.text, !name.contains("=") else {
                throw error(line, "path learned needs a name")
            }
            let kv = try keyValues(tokens.dropFirst(), allowed: ["path"], line: line)
            return .pathLearned(name: name, path: try int(required("path", kv, line: line), line: line))
        }
        if let args = suffix(text, after: "replaces channel ") {
            let parts = args.components(separatedBy: " with ")
            guard parts.count == 2, let slot = Int(parts[0]), !parts[1].isEmpty else {
                throw error(line, "replaces channel needs <slot> with <name>")
            }
            return .replacesChannel(slot: slot, name: parts[1])
        }
        if let args = suffix(text, after: "channel message ") {
            var tokens = try tokenize(args, line: line)
            var channel: String?
            if let last = tokens.last, !last.isQuoted, let name = suffix(last.text, after: "channel=") {
                channel = name
                tokens.removeLast()
            }
            let rest = tokens.map { $0.isQuoted ? "\"\($0.text)\"" : $0.text }.joined(separator: " ")
            let (from, body) = try fromAndText(rest, line: line)
            return .channelMessage(from: from, text: body, channel: channel)
        }
        if let args = suffix(text, after: "message ") {
            let tokens = try tokenize(args, line: line)
            let head = tokens.prefix(2).map { $0.isQuoted ? "\"\($0.text)\"" : $0.text }.joined(separator: " ")
            let (from, body) = try fromAndText(head, line: line)
            let kv = try keyValues(tokens.dropFirst(2), allowed: ["hops", "route", "snr", "via"], line: line)
            if let route = kv["route"], route != "direct" { throw error(line, "route must be direct: \(route)") }
            if [kv["route"], kv["hops"], kv["via"]].compactMap({ $0 }).count > 1 {
                throw error(line, "hops=, via= and route=direct exclude each other")
            }
            let route = try kv["via"].map { try via($0, line: line) } ?? []
            return .message(
                from: from, text: body, hops: route.isEmpty ? try kv["hops"].map { try int($0, line: line) } : route.count,
                directRoute: kv["route"] == "direct", snr: try kv["snr"].map { try double($0, line: line) }, via: route)
        }
        if let args = suffix(text, after: "advert ") {
            let tokens = try tokenize(args, line: line)
            guard let name = tokens.first?.text, !name.contains("=") else {
                throw error(line, "advert needs a name")
            }
            let kv = try keyValues(tokens.dropFirst(), allowed: ["type", "path", "snr", "lat", "lon", "via"], line: line)
            let repeaters = try kv["via"].map { try via($0, line: line) } ?? []
            if !repeaters.isEmpty, repeaters.count != (Int(kv["path"] ?? "") ?? -1) {
                throw error(line, "via= must name as many repeaters as path=")
            }
            return .advert(AdvertSetup(
                name: name,
                type: try nodeType(required("type", kv, line: line), line: line),
                path: try int(required("path", kv, line: line), line: line),
                snr: try kv["snr"].map { try double($0, line: line) },
                latitude: try kv["lat"].map { try double($0, line: line) },
                longitude: try kv["lon"].map { try double($0, line: line) },
                via: repeaters
            ))
        }
        throw error(line, "unknown radio event: \(text)")
    }

    /// `from=<name> "<text>"`
    func fromAndText(_ text: String, line: Int) throws -> (String, String) {
        let tokens = try tokenize(text, line: line)
        guard tokens.count == 2,
              !tokens[0].isQuoted, let from = suffix(tokens[0].text, after: "from="), !from.isEmpty,
              tokens[1].isQuoted
        else {
            throw error(line, "expected from=<name> \"<text>\": \(text)")
        }
        return (from, tokens[1].text)
    }

    // MARK: THEN

    func parseProjection(_ text: String) -> Projection? {
        switch text {
        case "status": return .status
        case "devices": return .devices
        case "device": return .device
        case "contacts": return .contacts
        case "neighbours": return .neighbours
        case "radio receives": return .radioReceives
        case "link offer": return .linkOffer
        case "frame log": return .frameLog
        case "reception": return .reception
        case "last heard": return .lastHeard
        case "chat public channel": return .chat(.publicChannel)
        case "channels": return .channels
        case "unread": return .unread
        case "direct messages": return .directMessages
        case "direct repeaters": return .directRepeaters
        case "farthest": return .farthest
        case "activity": return .activity
        case "discovery": return .discovery
        case "airtime": return .airtime
        case "spot finder": return .spotFinder
        case "ping": return .ping
        case "ping history": return .pingHistory
        case "ping route choices": return .pingRouteChoices
        case "weak link": return .weakLink
        case "ping progress": return .pingProgress
        case "contacts sync": return .contactsSync
        case "draft": return .draft
        case "room left": return .roomLeft
        case "map": return .map
        case "radio settings": return .radioSettings
        case "settings message": return .settingsMessage
        case "error": return .error
        case "advert status": return .advertStatus
        case "capabilities": return .capabilities
        case "mention suggestions": return .mentionSuggestions
        case "packets": return .packets
        default:
            if let name = suffix(text, after: "node ") { return .node(name) }
            if let name = suffix(text, after: "channel link ") { return .channelLink(name) }
            if let name = suffix(text, after: "radio setting ") { return .radioSetting(name) }
            if let name = suffix(text, after: "region check ") { return .regionCheck(name) }
            if text == "reactions public channel" { return .reactions(.publicChannel) }
            if let name = suffix(text, after: "reactions channel ") { return .reactions(.channel(name)) }
            if let name = suffix(text, after: "reactions ") { return .reactions(.contact(name)) }
            if text == "mentions of me public channel" { return .mentionsOfMe(.publicChannel) }
            if let name = suffix(text, after: "mentions of me channel ") { return .mentionsOfMe(.channel(name)) }
            if let name = suffix(text, after: "mentions of me ") { return .mentionsOfMe(.contact(name)) }
            if let name = suffix(text, after: "route of ") { return .routeOf(name) }
            if text == "path of last message public channel" { return .pathOfLastMessage(.publicChannel) }
            if let name = suffix(text, after: "path of last message channel ") { return .pathOfLastMessage(.channel(name)) }
            if let name = suffix(text, after: "path of last message ") { return .pathOfLastMessage(.contact(name)) }
            if let n = suffix(text, after: "path of packet ").flatMap(Int.init), n > 0 { return .pathOfPacket(n) }
            if text == "message times public channel" { return .messageTimes(.publicChannel) }
            if let name = suffix(text, after: "message times channel ") { return .messageTimes(.channel(name)) }
            if let name = suffix(text, after: "message times ") { return .messageTimes(.contact(name)) }
            if text == "message copies public channel" { return .messageCopies(.publicChannel) }
            if let name = suffix(text, after: "message copies channel ") { return .messageCopies(.channel(name)) }
            if let name = suffix(text, after: "message copies ") { return .messageCopies(.contact(name)) }
            if text == "new messages public channel" { return .newMessages(.publicChannel) }
            if let name = suffix(text, after: "new messages channel ") { return .newMessages(.channel(name)) }
            if let name = suffix(text, after: "new messages ") { return .newMessages(.contact(name)) }
            if text == "message details public channel" { return .messageDetails(.publicChannel) }
            if let name = suffix(text, after: "message details channel ") { return .messageDetails(.channel(name)) }
            if let name = suffix(text, after: "message details ") { return .messageDetails(.contact(name)) }
            if let name = suffix(text, after: "chat channel ") { return .chat(.channel(name)) }
            if let name = suffix(text, after: "chat ") { return .chat(.contact(name)) }
            return nil
        }
    }

    // MARK: Helpers

    struct Token {
        var text: String
        var isQuoted: Bool
    }

    /// Splits on spaces; `"…"` is a single token.
    func tokenize(_ text: String, line: Int) throws -> [Token] {
        var tokens: [Token] = []
        var currentText = ""
        var inQuotes = false
        var wasQuoted = false

        func flush() {
            if !currentText.isEmpty || wasQuoted {
                // `\n` inside quoted text is a newline (Specs/README.md).
                let text = wasQuoted ? currentText.replacingOccurrences(of: "\\n", with: "\n") : currentText
                tokens.append(Token(text: text, isQuoted: wasQuoted))
            }
            currentText = ""
            wasQuoted = false
        }

        for char in text {
            if char == "\"" {
                if inQuotes { inQuotes = false } else { inQuotes = true; wasQuoted = true }
            } else if char == " " && !inQuotes {
                flush()
            } else {
                currentText.append(char)
            }
        }
        if inQuotes { throw error(line, "unterminated quote: \(text)") }
        flush()
        return tokens
    }

    /// Takes `ids=<n> bytes` (bytes per repeater ID: 1, 2 or 3) out of `tokens`; 1 when absent.
    func idSize(_ tokens: ArraySlice<Token>, line: Int) throws -> (ArraySlice<Token>, Int) {
        guard let at = tokens.firstIndex(where: { !$0.isQuoted && $0.text.hasPrefix("ids=") }) else { return (tokens, 1) }
        let next = tokens.index(after: at)
        guard let size = Int(tokens[at].text.dropFirst(4)), (1...3).contains(size),
              next < tokens.endIndex, ["byte", "bytes"].contains(tokens[next].text)
        else { throw error(line, "expected ids=<1|2|3> bytes, got: \(tokens[at].text)") }
        var rest = tokens
        rest.removeSubrange(at...next)
        return (rest, size)
    }

    func keyValues(_ tokens: ArraySlice<Token>, allowed: Set<String>, line: Int) throws -> [String: String] {
        var result: [String: String] = [:]
        for token in tokens {
            let parts = token.text.split(separator: "=", maxSplits: 1).map(String.init)
            guard !token.isQuoted, parts.count == 2, !parts[1].isEmpty else {
                throw error(line, "expected key=value, got: \(token.text)")
            }
            guard allowed.contains(parts[0]) else {
                throw error(line, "unknown key '\(parts[0])' (allowed: \(allowed.sorted().joined(separator: ", ")))")
            }
            result[parts[0]] = parts[1]
        }
        return result
    }

    func required(_ key: String, _ args: [String: String], line: Int) throws -> String {
        guard let value = args[key] else { throw error(line, "missing \(key)=") }
        return value
    }

    func nodeType(_ text: String, line: Int) throws -> NodeType {
        guard let type = NodeType(rawValue: text) else {
            throw error(line, "type must be companion, repeater or room: \(text)")
        }
        return type
    }

    func int(_ text: String, line: Int) throws -> Int {
        guard let value = Int(text) else { throw error(line, "not an integer: \(text)") }
        return value
    }

    func double(_ text: String, line: Int) throws -> Double {
        guard let value = Double(text) else { throw error(line, "not a number: \(text)") }
        return value
    }

    /// `airtime limit <p>%`, `location sharing on|off`, `transmit power <n> dBm`, `auto-add all`,
    /// `auto-add <types> up to <n> hops`, `path hash size <n> byte(s)`
    func settingChange(_ text: String, line: Int) throws -> SettingChange {
        if let p = suffix(text, after: "airtime limit ").flatMap({ suffix($0, before: "%") }).flatMap(Int.init), (1...100).contains(p) {
            return .airtimeLimit(percent: p)
        }
        if text == "location sharing on" { return .locationSharing(true) }
        if text == "location sharing off" { return .locationSharing(false) }
        if let n = suffix(text, after: "transmit power ").flatMap({ suffix($0, before: " dBm") }).flatMap(Int.init) {
            return .transmitPower(dBm: n)
        }
        if text == "auto-add all" { return .autoAddAll }
        if text == "when full replace the oldest" { return .replaceOldestWhenFull(true) }
        if text == "when full stop adding" { return .replaceOldestWhenFull(false) }
        if let rest = suffix(text, after: "auto-add "), let range = rest.range(of: " up to "),
           let hops = suffix(String(rest[range.upperBound...]), before: " hops").flatMap(Int.init) {
            let types = rest[..<range.lowerBound].split(separator: ",").map(String.init)
            let known: Set = ["companions", "repeaters", "rooms", "sensors"]
            guard !types.isEmpty, types.allSatisfy(known.contains) else { throw error(line, "auto-add types: companions, repeaters, rooms, sensors") }
            return .autoAdd(types: types, upToHops: hops)
        }
        if let region = suffix(text, after: "default region ") { return .defaultRegion(region == "none" ? nil : region) }
        if let size = suffix(text, after: "path hash size ").flatMap({ $0.split(separator: " ").first }).flatMap({ Int($0) }), (1...3).contains(size) {
            return .pathHashSize(bytes: size)
        }
        throw error(line, "unknown setting change: \(text)")
    }

    /// `received=<n> errors=<n>`
    func packetCounters(_ tokens: ArraySlice<Token>, line: Int) throws -> PacketCounters {
        let kv = try keyValues(tokens, allowed: ["received", "errors"], line: line)
        return PacketCounters(
            received: try int(required("received", kv, line: line), line: line), errors: try int(required("errors", kv, line: line), line: line))
    }

    /// `tx=<s> rx=<s>`
    func airtime(_ tokens: ArraySlice<Token>, line: Int) throws -> Airtime {
        let kv = try keyValues(tokens, allowed: ["tx", "rx", "noise"], line: line)
        return Airtime(
            tx: try int(required("tx", kv, line: line), line: line), rx: try int(required("rx", kv, line: line), line: line),
            noise: try kv["noise"].map { try int($0, line: line) })
    }

    /// `<a>[,<b>…]`: repeater names in the order they passed the packet on.
    func via(_ text: String, line: Int) throws -> [String] {
        let names = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard !names.contains(where: \.isEmpty) else { throw error(line, "empty name in via=\(text)") }
        return names
    }

    /// `<n>m`, `<n>h` or `<n>d`, in seconds.
    func duration(_ text: String, line: Int) throws -> Int {
        let units = ["m": 60, "h": 3600, "d": 86400]
        guard let unit = text.last.map(String.init), let seconds = units[unit], let value = Int(text.dropLast()), value >= 0
        else { throw error(line, "expected <n>m, <n>h or <n>d: \(text)") }
        return value * seconds
    }

    func quoted(_ text: String, line: Int) throws -> String {
        let tokens = try tokenize(text, line: line)
        guard tokens.count == 1, tokens[0].isQuoted else {
            throw error(line, "expected a quoted text: \(text)")
        }
        return tokens[0].text
    }
}

private func splitFirstWord(_ text: String) -> (String, String) {
    guard let space = text.firstIndex(of: " ") else { return (text, "") }
    return (String(text[..<space]), text[space...].trimmingCharacters(in: .whitespaces))
}

private func suffix(_ text: String, before end: String) -> String? {
    guard text.hasSuffix(end) else { return nil }
    let rest = text.dropLast(end.count).trimmingCharacters(in: .whitespaces)
    return rest.isEmpty ? nil : rest
}

private func suffix(_ text: String, after prefix: String) -> String? {
    guard text.hasPrefix(prefix) else { return nil }
    let rest = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    return rest.isEmpty ? nil : rest
}
