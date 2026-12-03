import Foundation
import MeshCoreKit

/// In-memory `Transport` wired to a `RadioTwin`. Frames the app sends are answered synchronously
/// by the twin; every event handed to the client is counted by the `WorkTracker`.
public final class MockTransport: Transport, @unchecked Sendable {
    public let events: AsyncStream<TransportEvent>
    private let sink: AsyncStream<TransportEvent>.Continuation
    private let twin: RadioTwin
    private let tracker: WorkTracker
    private let lock = NSLock()
    private var scanning = false
    private var connected = false

    public init(twin: RadioTwin, tracker: WorkTracker) {
        (events, sink) = AsyncStream.makeStream(of: TransportEvent.self)
        self.twin = twin
        self.tracker = tracker
    }

    // MARK: Transport

    public func startScan() { lock.withLock { scanning = true } }
    public func stopScan() { lock.withLock { scanning = false } }

    public func connect(name: String) async throws {
        guard twin.isVisible, twin.deviceName == name else {
            throw TransportError.failed("device \(name) not found")
        }
        guard twin.acceptsConnection() else { throw TransportError.failed("the radio did not answer") }
        lock.withLock { connected = true }
        emit(.connected(name: name))
    }

    public func disconnect() {
        let wasConnected = lock.withLock { () -> Bool in
            defer { connected = false }
            return connected
        }
        if wasConnected { emit(.disconnected(reason: nil)) }
    }

    public func send(_ frame: Data) async throws {
        guard lock.withLock({ connected }) else { throw TransportError.notConnected }
        switch twin.linkDrop(for: frame) {
        case .afterWrite:
            _ = twin.receive(frame)  // the radio got it (and transmits it); its answer is lost with the link
            radioDropped()
            return
        case .duringWrite:
            // The radio got it, but the write never completes: like CoreBluetooth, the write fails first and the
            // disconnection is reported after.
            _ = twin.receive(frame)
            defer { radioDropped() }
            throw TransportError.disconnected("The connection has timed out unexpectedly.")
        case .none:
            break
        }
        for reply in twin.receive(frame) { emit(.frame(reply)) }
    }

    // MARK: Radio side, driven by the scenario

    /// `WHEN radio visible <name>`: the radio advertises; a scanning app discovers it.
    public func radioVisible(_ name: String) {
        twin.isVisible = true
        if lock.withLock({ scanning }), twin.deviceName == name { emit(.deviceDiscovered(name: name)) }
    }

    /// `WHEN radio disconnects`: the link drops and the radio is out of reach until visible again.
    public func radioDropped() {
        twin.isVisible = false
        let wasConnected = lock.withLock { () -> Bool in
            defer { connected = false }
            return connected
        }
        if wasConnected { emit(.disconnected(reason: "link lost")) }
    }

    /// `WHEN radio drops the link`: the link drops but the radio stays in reach; it is not announced to a scan.
    public func linkDropped() {
        let wasConnected = lock.withLock { () -> Bool in
            defer { connected = false }
            return connected
        }
        if wasConnected { emit(.disconnected(reason: "link lost")) }
    }

    /// Pushes from the radio reach the app only while connected.
    public func deliver(_ frames: [Data]) {
        guard lock.withLock({ connected }) else { return }
        for frame in frames { emit(.frame(frame)) }
    }

    private func emit(_ event: TransportEvent) {
        tracker.begin()
        sink.yield(event)
    }
}
