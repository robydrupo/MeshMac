import CryptoKit
import Foundation
import MeshCoreKit

// meshcore-cli-swift: talk to a MeshCore companion radio over BLE.
// It only reads: it never changes radio configuration and never transmits.
// Privacy: frame contents are never printed or written (they hold other nodes' data);
// each frame is shown only as a verdict: direction, frame type, length, decoded OK / failed.

let usageText = """
    usage:
      meshcore-cli-swift scan [--seconds N]
      meshcore-cli-swift info --device <name>
      meshcore-cli-swift verify --device <name> --out <file.log> [--seconds N]
      meshcore-cli-swift channel --device <name> --index <n>
      meshcore-cli-swift check --device <name> [--seconds N]
      meshcore-cli-swift channels --device <name>

    info    connects, runs the startup commands and prints a verdict per frame
            (direction, frame type, length, decoded OK / failed), never contents.
    verify  same, then only listens (until Ctrl-C or --seconds) and writes the
            verdicts to <file.log> with a summary per frame type. It does not
            fetch queued messages (that would remove them from the radio).
    channel prints the index and name of one channel slot (never its secret).
    channels lists the channel slots in use: index, name and the kind of key
            (Public, hashtag derived from the name, or private). Never the key.
    check   compares the radio settings with the EU/UK Narrow preset, checks that
            channel 0 holds the standard Public key (yes/no, never the key), then
            listens (default 120 s) and counts the packets heard per type. Nothing
            is written to disk; no contents, names or keys are printed.
    """

/// The only commands this tool sends (layouts and sources in MeshCoreKit `Frames.swift`).
enum Probe {
    static let appStart = Command.appStart(appName: "meshcore-cli-swift")
    /// Protocol version the app understands: 3, as in the spec example. Firmware >= 3 then sends V3 messages.
    static let deviceQuery = Command.deviceQuery(appVersion: 3)
    static let getContacts = Command.getContacts(since: nil)
}

// MARK: - Arguments

struct Arguments {
    var command: String
    var options: [String: String]

    init(_ argv: [String]) throws {
        guard let command = argv.first else { throw CLIError.usage }
        self.command = command
        var options: [String: String] = [:]
        var rest = argv.dropFirst()
        while let key = rest.popFirst() {
            guard key.hasPrefix("--"), let value = rest.popFirst() else { throw CLIError.usage }
            options[String(key.dropFirst(2))] = value
        }
        self.options = options
    }

    func required(_ key: String) throws -> String {
        guard let value = options[key] else { throw CLIError.message("missing --\(key)") }
        return value
    }

    func seconds(default value: Double?) throws -> Double? {
        guard let text = options["seconds"] else { return value }
        guard let seconds = Double(text), seconds > 0 else { throw CLIError.message("--seconds must be a positive number") }
        return seconds
    }
}

enum CLIError: Error, CustomStringConvertible {
    case usage
    case message(String)
    case timeout(String)

    var description: String {
        switch self {
        case .usage: usageText
        case .message(let text): text
        case .timeout(let what): "timed out waiting for \(what)"
        }
    }
}

// MARK: - Session: frames in/out, logging, request/response

/// Receives frames from the transport; `next` waits for the next one with a timeout.
actor Inbox {
    private var frames: [Data] = []
    private var waiter: (id: Int, continuation: CheckedContinuation<Data?, Never>)?
    private var nextID = 0
    private var closed = false

    func put(_ frame: Data) {
        if let waiter {
            self.waiter = nil
            waiter.continuation.resume(returning: frame)
        } else {
            frames.append(frame)
        }
    }

    func close() {
        closed = true
        waiter?.continuation.resume(returning: nil)
        waiter = nil
    }

    func next(timeout: Double) async -> Data? {
        if !frames.isEmpty { return frames.removeFirst() }
        if closed { return nil }
        nextID += 1
        let id = nextID
        Task {
            try? await Task.sleep(for: .seconds(timeout))
            self.expire(id)
        }
        return await withCheckedContinuation { waiter = (id, $0) }
    }

    private func expire(_ id: Int) {
        guard let waiter, waiter.id == id else { return }
        self.waiter = nil
        waiter.continuation.resume(returning: nil)
    }
}

final class Session: @unchecked Sendable {
    let transport = BLETransport()
    let inbox = Inbox()
    let start = Date()
    private let lock = NSLock()
    private let output: FileHandle?
    /// When false, frames are tallied but no verdict line is printed.
    var printsVerdicts = true
    /// Called for every frame from the radio (before decoding), under no lock.
    var onFrame: (@Sendable (Data) -> Void)?
    /// Per frame type: (decoded OK, failed).
    private var tally: [String: (ok: Int, failed: Int)] = [:]

    init(output: FileHandle? = nil) {
        self.output = output
        Task { [transport, inbox] in
            for await event in transport.events {
                switch event {
                case .frame(let data):
                    self.onFrame?(data)
                    self.log(.radioToApp, data)
                    await inbox.put(data)
                case .disconnected(let reason):
                    printErr("disconnected after \(Int(Date().timeIntervalSince(self.start))) s\(reason.map { ": \($0)" } ?? "")")
                    await inbox.close()
                case .bluetoothState(let state) where state != .poweredOn && state != .unknown:
                    printErr("Bluetooth is \(state.rawValue)")
                    await inbox.close()
                default:
                    break
                }
            }
        }
    }

    /// Writes a verdict line: direction, frame type, length, decoded OK / failed. Never the contents.
    func log(_ direction: FrameDirection, _ data: Data) {
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        let code = data.first.map { String(format: "0x%02x", $0) } ?? "empty"
        let name: String
        let verdict: String
        var ok = true
        do {
            name = direction == .appToRadio
                ? try FrameCodec.decodeCommand(data).name
                : try FrameCodec.decodeRadioFrame(data).name
            verdict = "decoded OK"
        } catch FrameDecodingError.unknownCode {
            name = "code \(code)"
            verdict = "not in codec"
        } catch {
            name = "code \(code)"
            verdict = "FAILED: \(error)"
            ok = false
        }
        let line = "\(ms)  \(direction.rawValue)  \(name)  \(data.count) bytes  \(verdict)\n"
        lock.lock()
        defer { lock.unlock() }
        var counts = tally[name] ?? (0, 0)
        if ok { counts.ok += 1 } else { counts.failed += 1 }
        tally[name] = counts
        if printsVerdicts {
            FileHandle.standardOutput.write(Data(line.utf8))  // unbuffered, so it never interleaves with stderr
        }
        output?.write(Data(line.utf8))
    }

    /// One line per frame type, for the end of a verification log.
    func writeSummary() {
        lock.lock()
        defer { lock.unlock() }
        var lines = ["# summary: frame type  decoded OK  failed"]
        for (name, counts) in tally.sorted(by: { $0.key < $1.key }) {
            lines.append("# \(name)  \(counts.ok)  \(counts.failed)")
        }
        let text = lines.joined(separator: "\n") + "\n"
        FileHandle.standardOutput.write(Data(text.utf8))
        output?.write(Data(text.utf8))
    }

    func connect(_ name: String) async throws {
        printErr("connecting to \(name)… (if macOS asks for a pairing PIN, enter the one on the radio's screen, default 123456)")
        try await withTimeout(seconds: 60, what: "connection to \(name)") {
            try await self.transport.connect(name: name)
        }
        printErr("connected")
    }

    /// Sends a command and collects responses (pushes are logged but skipped) until `isLast` matches.
    func request(_ command: Command, until isLast: (Response) -> Bool) async throws -> [Response] {
        let frame = FrameCodec.encode(command)
        log(.appToRadio, frame)
        try await transport.send(frame)
        var responses: [Response] = []
        while true {
            // Spec "best practices": default command timeout 5 s.
            guard let reply = await inbox.next(timeout: 5) else { throw CLIError.timeout("reply to \(command.name)") }
            guard case .response(let response) = try? FrameCodec.decodeRadioFrame(reply) else { continue }
            responses.append(response)
            if case .error(let code) = response {
                throw CLIError.message("radio replied with an error to \(command.name): code \(code.map(String.init) ?? "none")")
            }
            if isLast(response) { return responses }
        }
    }

    @discardableResult
    func startup() async throws -> SelfInfo? {
        let selfInfo = try await request(Probe.appStart) { if case .selfInfo = $0 { true } else { false } }
        _ = try await request(Probe.deviceQuery) { if case .deviceInfo = $0 { true } else { false } }
        let contacts = try await request(Probe.getContacts) { if case .endOfContacts = $0 { true } else { false } }
        printErr("startup done (\(contacts.count) frames in reply to GET_CONTACTS)")
        if case .selfInfo(let info) = selfInfo.last { return info }
        return nil
    }
}

func withTimeout<T: Sendable>(seconds: Double, what: String, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await body() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw CLIError.timeout(what)
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

func printErr(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

/// Resolves on Ctrl-C.
func waitForInterrupt() async {
    signal(SIGINT, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGINT)
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        source.setEventHandler {
            source.cancel()
            continuation.resume()
        }
        source.resume()
    }
}

// MARK: - Commands

func scan(seconds: Double) async {
    let transport = BLETransport()
    printErr("scanning for \(seconds.formatted()) s (radios connected to another client do not advertise)…")
    transport.startScan()
    let listener = Task {
        for await event in transport.events {
            switch event {
            case .deviceDiscovered(let name): print(name)
            case .bluetoothState(let state) where state != .poweredOn && state != .unknown:
                printErr("Bluetooth is \(state.rawValue)")
            default: break
            }
        }
    }
    try? await Task.sleep(for: .seconds(seconds))
    transport.stopScan()
    listener.cancel()
}

func info(device: String) async throws {
    let session = Session()
    defer { session.transport.disconnect() }
    try await session.connect(device)
    try await session.startup()
}

func verify(device: String, path: String, seconds: Double?) async throws {
    guard FileManager.default.createFile(atPath: path, contents: nil),
          let handle = FileHandle(forWritingAtPath: path)
    else { throw CLIError.message("cannot create \(path)") }
    defer { try? handle.close() }
    handle.write(Data("# meshcore-cli-swift verify: verdicts only, no frame contents\n".utf8))

    let session = Session(output: handle)
    defer { session.transport.disconnect() }
    try await session.connect(device)
    try await session.startup()

    if let seconds {
        printErr("listening for \(seconds.formatted()) s (no transmissions)…")
        try? await Task.sleep(for: .seconds(seconds))
    } else {
        printErr("listening (no transmissions); press Ctrl-C to stop")
        await waitForInterrupt()
    }
    session.writeSummary()
    printErr("saved \(path)")
}

func channel(device: String, index: UInt8) async throws {
    let session = Session()
    defer { session.transport.disconnect() }
    try await session.connect(device)
    try await session.startup()
    let replies = try await session.request(.getChannel(index: index)) {
        if case .channelInfo = $0 { true } else { false }
    }
    guard case .channelInfo(let i, let name, _) = replies.last else { throw CLIError.message("no CHANNEL_INFO") }
    printErr("channel \(i): \"\(name)\"")  // the secret is deliberately not printed
}

/// Counts what the radio hears, by packet type. Only counters: no contents, names or keys.
final class HeardTally: @unchecked Sendable {
    private let lock = NSLock()
    private let publicChannelHash: UInt8
    private(set) var byType: [String: Int] = [:]
    private(set) var publicGroupText = 0
    /// Public channel packets whose MAC checks out with the Public key (decrypted text discarded at once).
    private(set) var publicVerified = 0
    private(set) var messageWaiting = 0
    private(set) var snr: [Double] = []

    init(publicChannelHash: UInt8) { self.publicChannelHash = publicChannelHash }

    func add(_ data: Data) {
        guard let frame = try? FrameCodec.decodeRadioFrame(data), case .push(let push) = frame else { return }
        lock.lock()
        defer { lock.unlock() }
        switch push {
        case .messageWaiting:
            messageWaiting += 1
        case .rxLog(let snr, _, let raw):
            self.snr.append(snr)
            guard let packet = try? FrameCodec.decodePacket(raw) else {
                byType["undecodable", default: 0] += 1
                return
            }
            byType[Self.typeName(packet.payloadType), default: 0] += 1
            // PAYLOAD_TYPE_GRP_TXT: first payload byte is the channel hash (Mesh.cpp:226-228).
            if packet.payloadType == 0x05, packet.payload.first == publicChannelHash {
                publicGroupText += 1
                // Confirms the channel crypto layout (Specs/codec/channel-crypto.md) on real traffic.
                if ChannelCrypto.decrypt(secret: ChannelCrypto.publicKey, payload: packet.payload) != nil { publicVerified += 1 }
            }
        default:
            break
        }
    }

    /// `PAYLOAD_TYPE_*` (Packet.h:19-32).
    static func typeName(_ type: UInt8) -> String {
        switch type {
        case 0x00: "REQ"
        case 0x01: "RESPONSE"
        case 0x02: "TXT_MSG (direct message)"
        case 0x03: "ACK"
        case 0x04: "ADVERT"
        case 0x05: "GRP_TXT (channel message)"
        case 0x06: "GRP_DATA"
        case 0x07: "ANON_REQ"
        case 0x08: "PATH"
        case 0x09: "TRACE"
        case 0x0A: "MULTIPART"
        case 0x0B: "CONTROL"
        case 0x0F: "RAW_CUSTOM"
        default: String(format: "type 0x%02x", type)
        }
    }
}

/// The well-known Public channel key (MyMesh.cpp:114, `PUBLIC_GROUP_PSK`).
let publicGroupSecret = Data(base64Encoded: "izOH6cXN6mrJ5e26oRXNcg==")!

func check(device: String, seconds: Double) async throws {
    let session = Session()
    session.printsVerdicts = false
    defer { session.transport.disconnect() }
    try await session.connect(device)
    guard let me = try await session.startup() else { throw CLIError.message("no SELF_INFO") }

    // EU/UK Narrow preset: firmware platformio.ini:29-31 (869.618 MHz, 62.5 kHz, SF8) and CR 8.
    func mark(_ ok: Bool) -> String { ok ? "OK " : "!! " }
    print("Radio settings (compared with the EU/UK Narrow preset 869.618 MHz / 62.5 kHz / SF8):")
    print("  \(mark(me.frequencyKHz == 869_618))frequency  \(Double(me.frequencyKHz) / 1000) MHz")
    print("  \(mark(me.bandwidthHz == 62_500))bandwidth  \(Double(me.bandwidthHz) / 1000) kHz")
    print("  \(mark(me.spreadingFactor == 8))spreading factor  \(me.spreadingFactor)")
    // Not compared: the LoRa explicit header carries the coding rate, so any CR is received.
    print("     coding rate  4/\(me.codingRate)")
    print("     tx power  \(me.txPower) dBm (max \(me.maxTxPower))")
    print("     contacts added  \(me.manualAddContacts == 0 ? "automatically" : "manually only")")

    let replies = try await session.request(.getChannel(index: 0)) { if case .channelInfo = $0 { true } else { false } }
    guard case .channelInfo(_, let name, let secret) = replies.last else { throw CLIError.message("no CHANNEL_INFO") }
    let isPublic = secret.prefix(16) == publicGroupSecret && secret.dropFirst(16).allSatisfy { $0 == 0 }
    print("Channel 0  \"\(name)\"  \(isPublic ? "OK holds the standard Public key" : "!! does NOT hold the standard Public key")")

    // GET_DEVICE_TIME 0x05 -> CURR_TIME 0x09 + uint32 LE seconds (MyMesh.cpp:1281-1286). Not in the codec yet:
    // raw bytes here, only to confirm the layout on the radio. Local query, nothing transmitted.
    let timeQuery = Data([0x05])
    session.log(.appToRadio, timeQuery)
    try await session.transport.send(timeQuery)
    var radioTime: UInt32?
    while radioTime == nil, let reply = await session.inbox.next(timeout: 5) {
        if reply.count == 5, reply[0] == 0x09 {
            radioTime = reply.dropFirst().withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian
        }
    }
    if let radioTime {
        let offset = Int(radioTime) - Int(Date().timeIntervalSince1970)
        print("Radio clock  CURR_TIME reply decoded (5 bytes)  offset from this Mac: \(offset) s")
    } else {
        print("Radio clock  !! no CURR_TIME reply")
    }

    // GET_STATS radio (MyMesh.cpp:1914-1945): airtime counters and noise floor. Local query.
    let stats = try await session.request(.getStats(type: 1)) { if case .statsRadio = $0 { true } else { false } }
    if case .statsRadio(let noise, _, _, let tx, let rx) = stats.last {
        print("Radio stats  STATS reply decoded  transmit airtime \(tx) s, receive airtime \(rx) s since boot, noise floor \(noise) dBm")
    }
    // GET_STATS packets (MyMesh.cpp:1943-1961): packet counters. Local query.
    let pstats = try await session.request(.getStats(type: 2)) { if case .statsPackets = $0 { true } else { false } }
    if case .statsPackets(let p) = pstats.last {
        print("Packet stats  STATS reply decoded  received \(p.received), receive errors \(p.receiveErrors), sent \(p.sent) since boot")
    }
    // Path hash size used when sending: DEVICE_INFO byte 81 (spec; MyMesh.cpp:1074). Repeaters older than
    // firmware 1.14 only forward 1-byte hashes (docs FAQ 3.9.4).
    let info = try await session.request(Probe.deviceQuery) { if case .deviceInfo = $0 { true } else { false } }
    if case .deviceInfo(let d) = info.last, let mode = d.pathHashMode {
        print("Path hash  \(mode + 1)-byte IDs when sending\(mode == 0 ? "" : "  (!! repeaters older than firmware 1.14 drop these)")")
    }
    // GET_DEFAULT_FLOOD_SCOPE 0x40 -> 0x1C, then 31-byte name + 16-byte key, or nothing (MyMesh.cpp:2006-2014).
    // Raw bytes: only to show the region name; the key is not printed.
    session.log(.appToRadio, Data([0x40]))
    try await session.transport.send(Data([0x40]))
    while let reply = await session.inbox.next(timeout: 5) {
        guard reply.first == 0x1C else { continue }
        if reply.count >= 32 {
            let name = String(decoding: reply[1..<32].prefix { $0 != 0 }, as: UTF8.self)
            print("Flood scope  region \"\(name)\": my floods carry this region's code; repeaters outside it may not forward them")
        } else {
            print("Flood scope  none (unscoped floods)")
        }
        break
    }

    // Channel hash = first byte of SHA-256 of the 16-byte key (BaseChatMesh.cpp:918).
    let tally = HeardTally(publicChannelHash: Array(SHA256.hash(data: publicGroupSecret)).first!)
    session.onFrame = { tally.add($0) }
    printErr("listening for \(seconds.formatted()) s (no transmissions)…")
    try? await Task.sleep(for: .seconds(seconds))
    session.onFrame = nil

    let total = tally.byType.values.reduce(0, +)
    print("Heard in \(seconds.formatted()) s: \(total) packets")
    for (type, count) in tally.byType.sorted(by: { $0.value > $1.value }) { print("  \(count)  \(type)") }
    print("  of which Public channel messages: \(tally.publicGroupText), MAC verified with the Public key: \(tally.publicVerified)")
    print("  'message waiting' notices from the radio: \(tally.messageWaiting)")
    if let low = tally.snr.min(), let high = tally.snr.max() {
        print("  SNR range  \(low) … \(high) dB")
    }
}

func channels(device: String) async throws {
    let session = Session()
    session.printsVerdicts = false
    defer { session.transport.disconnect() }
    try await session.connect(device)
    try await session.startup()
    let info = try await session.request(Probe.deviceQuery) { if case .deviceInfo = $0 { true } else { false } }
    guard case .deviceInfo(let d) = info.last else { throw CLIError.message("no DEVICE_INFO") }
    // Empty slots answer with an empty name (BaseChatMesh.cpp:926-931; MyMesh.cpp:1752-1764).
    for index in 0..<d.maxChannels {
        let replies = try await session.request(.getChannel(index: index)) { if case .channelInfo = $0 { true } else { false } }
        guard case .channelInfo(_, let name, let secret) = replies.last, !name.isEmpty else { continue }
        // Hashtag channels: key = first 16 bytes of SHA-256 of the name (spec "companion protocol").
        let kind = secret == ChannelCrypto.publicKey ? "Public key"
            : secret == Data(SHA256.hash(data: Data(name.utf8))).prefix(16) ? "hashtag key (derived from the name)"
            : "private key"
        print("  \(index)  \(name)  \(kind)")
    }
}

// MARK: - Main

do {
    let args = try Arguments(Array(CommandLine.arguments.dropFirst()))
    switch args.command {
    case "scan": await scan(seconds: try args.seconds(default: 5) ?? 5)
    case "info": try await info(device: try args.required("device"))
    case "channel":
        guard let index = UInt8(try args.required("index")) else { throw CLIError.message("--index must be 0-255") }
        try await channel(device: try args.required("device"), index: index)
    case "channels": try await channels(device: try args.required("device"))
    case "check":
        try await check(device: try args.required("device"), seconds: try args.seconds(default: 120) ?? 120)
    case "verify":
        try await verify(device: try args.required("device"), path: try args.required("out"), seconds: try args.seconds(default: nil))
    default: throw CLIError.usage
    }
    // Let the disconnect reach the radio before exiting.
    try? await Task.sleep(for: .milliseconds(300))
} catch {
    printErr("\(error)")
    exit(1)
}
