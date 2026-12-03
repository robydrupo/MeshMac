import CoreBluetooth
import Foundation

/// `Transport` over Bluetooth LE, Nordic UART Service (see CLAUDE.md, "Transport").
///
/// All CoreBluetooth state lives on `queue`; public methods hop onto it.
/// Pairing: the firmware uses a static PIN with bonding, so macOS shows its PIN dialog when
/// notifications are enabled on TX. `connect` waits for that, so callers should allow time for it.
public final class BLETransport: NSObject, Transport, @unchecked Sendable {
    public static var serviceUUID: CBUUID { CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E") }
    /// App writes here.
    public static var rxUUID: CBUUID { CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E") }
    /// Radio notifies here.
    public static var txUUID: CBUUID { CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E") }
    /// `MAX_FRAME_SIZE` in firmware `src/helpers/BaseSerialInterface.h` (companion-v1.18.0).
    public static let maxFrameSize = 176

    public let events: AsyncStream<TransportEvent>
    private let sink: AsyncStream<TransportEvent>.Continuation
    private let queue = DispatchQueue(label: "MeshCoreKit.BLETransport")
    private var central: CBCentralManager!

    // Queue-confined state.
    private var state: BluetoothState = .unknown
    private var wantsScan = false
    private var discovered: [String: CBPeripheral] = [:]
    /// Names reported during the current scan: each scan reports every radio again, so a reconnection (which waits
    /// for its radio to be found) is not stuck behind an earlier sighting.
    private var announced: Set<String> = []
    /// Identifies the current connection attempt, so a late timeout or callback for an older one is ignored.
    private var attempt = 0
    /// How long to wait for the radio to accept a connection (it may be out of range or connected to the phone).
    /// The first pairing waits for the PIN dialog, so this is generous.
    public static let connectTimeout: TimeInterval = 45
    private var targetName: String?
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var pendingConnect: CheckedContinuation<Void, Error>?
    private var pendingWrite: CheckedContinuation<Void, Error>?
    /// Diagnostics: when the current write started, and when the link last carried a frame either way.
    private var writeStartedAt: Date?
    private var lastTraffic: Date?
    private var connectedAt: Date?
    private let log = Diagnostics.bluetooth

    public override init() {
        (events, sink) = AsyncStream.makeStream(of: TransportEvent.self)
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    deinit { sink.finish() }

    // MARK: Transport

    public func startScan() {
        queue.async {
            self.wantsScan = true
            self.announced.removeAll()
            if self.central.isScanning { self.central.stopScan() }  // restart, so radios already seen are reported again
            self.scanIfPossible()
        }
    }

    public func stopScan() {
        queue.async {
            self.wantsScan = false
            if self.central.isScanning { self.central.stopScan() }
        }
    }

    public func connect(name: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.pendingConnect == nil, self.peripheral == nil else {
                    continuation.resume(throwing: TransportError.busy)
                    return
                }
                self.pendingConnect = continuation
                self.targetName = name
                if let known = self.discovered[name] {
                    self.log.notice("connect: radio already known, connecting directly")
                    self.startConnecting(known)
                } else {
                    self.log.notice("connect: radio not seen yet, scanning for it")
                    self.wantsScan = true
                    self.scanIfPossible()
                }
            }
        }
    }

    public func disconnect() {
        queue.async {
            self.log.notice("disconnect requested by the app")
            self.targetName = nil
            self.failPending(TransportError.cancelled)
            let wasConnected = self.rx != nil
            self.release()
            // CoreBluetooth may report the end of a cancelled attempt late, or not at all: report it now.
            if wasConnected { self.sink.yield(.disconnected(reason: nil)) }
        }
    }

    public func send(_ frame: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let peripheral = self.peripheral, let rx = self.rx else {
                    continuation.resume(throwing: TransportError.notConnected)
                    return
                }
                let max = min(Self.maxFrameSize, peripheral.maximumWriteValueLength(for: .withResponse))
                guard frame.count <= max else {
                    self.log.error("write refused: \(frame.count, privacy: .public) B is over the \(max, privacy: .public) B limit")
                    continuation.resume(throwing: TransportError.frameTooLarge(size: frame.count, max: max))
                    return
                }
                guard self.pendingWrite == nil else {
                    self.log.error("write refused: another write is still in progress")
                    continuation.resume(throwing: TransportError.busy)
                    return
                }
                self.pendingWrite = continuation
                self.writeStartedAt = Date()
                // With response, as recommended by the spec for reliability.
                peripheral.writeValue(frame, for: rx, type: .withResponse)
            }
        }
    }

    // MARK: Helpers (on queue)

    private func scanIfPossible() {
        guard wantsScan, state == .poweredOn, !central.isScanning else { return }
        central.scanForPeripherals(withServices: [Self.serviceUUID])
    }

    private func startConnecting(_ peripheral: CBPeripheral) {
        wantsScan = false
        if central.isScanning { central.stopScan() }
        self.peripheral = peripheral
        peripheral.delegate = self
        attempt += 1
        let thisAttempt = attempt
        log.notice("connecting to the radio (attempt \(thisAttempt, privacy: .public))")
        central.connect(peripheral)
        // CoreBluetooth never gives up on its own: without this, an unreachable radio blocks every later attempt.
        queue.asyncAfter(deadline: .now() + Self.connectTimeout) {
            guard self.attempt == thisAttempt, self.pendingConnect != nil else { return }
            self.log.error("connect timed out after \(Int(Self.connectTimeout), privacy: .public) s")
            self.release()
            self.pendingConnect?.resume(throwing: TransportError.failed(
                "the radio did not answer (out of range, switched off, or connected to another device?)"))
            self.pendingConnect = nil
        }
    }

    /// Drops the current peripheral at once (its late callbacks are then ignored), so a new attempt can start.
    private func release() {
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        rx = nil
        attempt += 1
    }

    private func failPending(_ error: Error) {
        pendingConnect?.resume(throwing: error)
        pendingConnect = nil
        pendingWrite?.resume(throwing: error)
        pendingWrite = nil
    }

    private func abortConnection(_ error: TransportError) {
        release()
        pendingConnect?.resume(throwing: error)
        pendingConnect = nil
    }

    private static func name(of peripheral: CBPeripheral, advertisement: [String: Any]) -> String? {
        (advertisement[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
    }
}

// MARK: - CBCentralManagerDelegate

extension BLETransport: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let newState: BluetoothState = switch central.state {
        case .poweredOn: .poweredOn
        case .poweredOff: .poweredOff
        case .unauthorized: .unauthorized
        case .unsupported: .unsupported
        default: .unknown
        }
        state = newState
        log.notice("Bluetooth state: \(String(describing: newState), privacy: .public)")
        sink.yield(.bluetoothState(newState))
        if newState == .poweredOn {
            scanIfPossible()
        } else if newState != .unknown {
            failPending(TransportError.bluetoothUnavailable(newState))
        }
    }

    public func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        guard let name = Self.name(of: peripheral, advertisement: advertisementData) else { return }
        if announced.insert(name).inserted { sink.yield(.deviceDiscovered(name: name)) }
        discovered[name] = peripheral
        if name == targetName, self.peripheral == nil, pendingConnect != nil {
            log.notice("radio found in the scan (RSSI \(RSSI.intValue, privacy: .public) dBm)")
            startConnecting(peripheral)
        }
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }  // an attempt already given up
        connectedAt = Date()
        log.notice("link up; max write \(peripheral.maximumWriteValueLength(for: .withResponse), privacy: .public) B")
        peripheral.discoverServices([Self.serviceUUID])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        log.error("connect failed: \(Diagnostics.describe(error), privacy: .public)")
        self.peripheral = nil
        pendingConnect?.resume(throwing: TransportError.failed(error?.localizedDescription ?? "connection failed"))
        pendingConnect = nil
    }

    public func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
    ) {
        guard peripheral === self.peripheral else { return }  // already released (disconnect, timeout, abort)
        let now = Date()
        let up = connectedAt.map { String(format: "%.1f", now.timeIntervalSince($0)) } ?? "?"
        let quiet = lastTraffic.map { String(format: "%.1f", now.timeIntervalSince($0)) } ?? "?"
        let writing = writeStartedAt.map { String(format: "a write pending for %.1f s", now.timeIntervalSince($0)) } ?? "no write pending"
        log.error("link lost: \(Diagnostics.describe(error), privacy: .public); up \(up, privacy: .public) s, last frame \(quiet, privacy: .public) s ago, \(writing, privacy: .public)")
        connectedAt = nil
        writeStartedAt = nil
        let reason = error?.localizedDescription
        self.peripheral = nil
        rx = nil
        failPending(TransportError.disconnected(reason))
        sink.yield(.disconnected(reason: reason))
    }
}

// MARK: - CBPeripheralDelegate

extension BLETransport: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
            abortConnection(.serviceNotFound)
            return
        }
        peripheral.discoverCharacteristics([Self.rxUUID, Self.txUUID], for: service)
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        let characteristics = service.characteristics ?? []
        guard let rx = characteristics.first(where: { $0.uuid == Self.rxUUID }),
              let tx = characteristics.first(where: { $0.uuid == Self.txUUID })
        else {
            abortConnection(.serviceNotFound)
            return
        }
        self.rx = rx
        // Enabling notifications is what triggers the macOS pairing (PIN) dialog.
        peripheral.setNotifyValue(true, for: tx)
    }

    public func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.txUUID else { return }
        if let error {
            log.error("subscribe failed: \(Diagnostics.describe(error), privacy: .public)")
            abortConnection(.failed("cannot subscribe to the radio (pairing refused or PIN wrong?): \(error.localizedDescription)"))
            return
        }
        guard characteristic.isNotifying, let continuation = pendingConnect else { return }
        pendingConnect = nil
        sink.yield(.connected(name: targetName ?? peripheral.name ?? "?"))
        continuation.resume()
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.txUUID, error == nil,
              let value = characteristic.value else { return }
        lastTraffic = Date()
        sink.yield(.frame(value))
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let continuation = pendingWrite else { return }
        pendingWrite = nil
        let took = writeStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        writeStartedAt = nil
        lastTraffic = Date()
        if let error {
            log.error("write failed after \(String(format: "%.2f", took), privacy: .public) s: \(Diagnostics.describe(error), privacy: .public)")
        } else if took > 1 {
            log.notice("slow write: \(String(format: "%.2f", took), privacy: .public) s")
        }
        if let error {
            continuation.resume(throwing: TransportError.failed(error.localizedDescription))
        } else {
            continuation.resume()
        }
    }
}
