import Foundation

/// Counts asynchronous work in flight, so tests can wait until everything triggered by an action
/// has been processed ("settle") instead of sleeping. Production code passes `nil` and pays nothing.
///
/// Rule: whoever hands work to someone else calls `begin()` *before* handing it over; whoever
/// finishes that work calls `end()`. Follow-up work begins before the current work ends, so the
/// count only reaches zero when the whole chain is done.
public final class WorkTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func begin() {
        lock.withLock { count += 1 }
    }

    public func end() {
        let ready: [CheckedContinuation<Void, Never>] = lock.withLock {
            count -= 1
            precondition(count >= 0, "WorkTracker.end() without begin()")
            guard count == 0 else { return [] }
            defer { waiters.removeAll() }
            return waiters
        }
        ready.forEach { $0.resume() }
    }

    public var isIdle: Bool { lock.withLock { count == 0 } }

    public func waitUntilIdle() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let idle = lock.withLock {
                if count == 0 { return true }
                waiters.append(continuation)
                return false
            }
            if idle { continuation.resume() }
        }
    }
}

extension Optional where Wrapped == WorkTracker {
    func begin() { self?.begin() }
    func end() { self?.end() }
}
