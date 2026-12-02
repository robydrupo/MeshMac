import Foundation

/// Bluetooth availability as reported by the system.
public enum BluetoothState: String, Sendable, Equatable {
    case poweredOn = "powered on"
    case poweredOff = "powered off"
    case unauthorized = "not authorized"
    case unsupported = "not supported"
    case unknown = "unknown"
}

/// Everything a transport reports. It carries frames, never interprets them.
public enum TransportEvent: Sendable, Equatable {
    case bluetoothState(BluetoothState)
    case deviceDiscovered(name: String)
    case connected(name: String)
    /// One frame = one notification on the TX characteristic.
    case frame(Data)
    case disconnected(reason: String?)
}

public enum TransportError: Error, Sendable, Equatable, CustomStringConvertible {
    case bluetoothUnavailable(BluetoothState)
    case notConnected
    case busy
    case frameTooLarge(size: Int, max: Int)
    case serviceNotFound
    case disconnected(String?)
    case cancelled
    case failed(String)

    public var description: String {
        switch self {
        case .bluetoothUnavailable(let state): "Bluetooth is \(state.rawValue)"
        case .notConnected: "not connected"
        case .busy: "another operation is in progress"
        case .frameTooLarge(let size, let max): "frame of \(size) bytes exceeds the maximum of \(max)"
        case .serviceNotFound: "the device does not expose the Nordic UART Service"
        case .disconnected(let reason): "disconnected" + (reason.map { ": \($0)" } ?? "")
        case .cancelled: "cancelled"
        case .failed(let message): message
        }
    }
}

/// Moves companion-protocol frames to and from a radio. No protocol knowledge.
public protocol Transport: AnyObject, Sendable {
    var events: AsyncStream<TransportEvent> { get }
    func startScan()
    func stopScan()
    /// Connects to the device with this advertised name; returns once frames can flow.
    func connect(name: String) async throws
    func disconnect()
    /// Sends one frame (one write).
    func send(_ frame: Data) async throws
}
