import Foundation
import Testing
@testable import MeshCoreKit

/// Answers each command with scripted frames, optionally spaced out in time.
final class ScriptedTransport: Transport, @unchecked Sendable {
    let events: AsyncStream<TransportEvent>
    private let sink: AsyncStream<TransportEvent>.Continuation
    private let lock = NSLock()
    private var replies: [UInt8: [Data]] = [:]
    private var gap: Duration = .zero
    private var _disconnects = 0
    var disconnects: Int { lock.withLock { _disconnects } }

    init(gap: Duration = .zero) {
        (events, sink) = AsyncStream.makeStream(of: TransportEvent.self)
        self.gap = gap
    }

    func reply(to code: UInt8, with frames: [RadioFrame]) {
        lock.withLock { replies[code] = frames.map(FrameCodec.encode) }
    }

    func startScan() {}
    func stopScan() {}
    func connect(name: String) async throws {}
    func disconnect() { lock.withLock { _disconnects += 1 } }

    func send(_ frame: Data) async throws {
        let frames = lock.withLock { replies[frame[0]] ?? [] }
        let gap = self.gap
        let sink = self.sink
        Task {
            for data in frames {
                try? await Task.sleep(for: gap)
                sink.yield(.frame(data))
            }
        }
    }
}

@Suite struct MeshCoreClientTests {
    static let contact = ContactFrame(
        publicKey: Data(repeating: 0x5a, count: 32), type: .repeater, flags: 0, outPathLength: .unknown,
        outPath: Data(), name: "Rocca", lastAdvertTimestamp: 1, latitude: 0, longitude: 0, lastModified: 2)

    /// 10 contact frames 40 ms apart take 400 ms in total, longer than the 150 ms timeout, but frames keep
    /// coming: the reply must not time out (seen live with ~180 contacts and a 5 s timeout).
    @Test func longMultiFrameReplyDoesNotTimeOut() async throws {
        let transport = ScriptedTransport(gap: .milliseconds(40))
        transport.reply(to: 0x04, with: [.response(.contactsStart(total: 10))]
            + Array(repeating: .response(.contact(Self.contact)), count: 10)
            + [.response(.endOfContacts(mostRecentLastModified: 2))])
        let client = MeshCoreClient(transport: transport, replyTimeout: .milliseconds(150))
        let (contacts, _) = try await client.getContacts(since: nil)
        #expect(contacts.count == 10)
    }

    @Test func silenceStillTimesOut() async throws {
        let transport = ScriptedTransport()
        let client = MeshCoreClient(transport: transport, replyTimeout: .milliseconds(100))
        await #expect(throws: ClientError.timeout(Command.getContacts(since: nil).name)) {
            _ = try await client.getContacts(since: nil)
        }
    }

    /// A failed startup must release the link, or the next connect finds it "in progress".
    @Test func failedStartupClosesTheLink() async throws {
        let transport = ScriptedTransport()  // never answers APP_START
        let client = MeshCoreClient(transport: transport, replyTimeout: .milliseconds(100))
        await #expect(throws: (any Error).self) { _ = try await client.connect(name: "MeshCore-Base") }
        #expect(transport.disconnects == 1)
    }
}
