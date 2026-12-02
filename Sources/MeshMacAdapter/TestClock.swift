import Foundation

/// A clock the scenarios control (`WHEN time passes …`), shared by the app and the radio twin.
/// Starts at the twin's fixed time and only moves forward when told to.
public final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt32

    public init(seconds: UInt32) { value = seconds }

    /// Seconds since 1970.
    public var seconds: UInt32 { lock.withLock { value } }

    public var date: Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    public func advance(by seconds: Int) { lock.withLock { value += UInt32(seconds) } }
}
