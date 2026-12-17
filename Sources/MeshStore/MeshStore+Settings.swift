import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Radio settings (read-only)

    func applySelfInfo(_ info: SelfInfo) {
        device?.txPower = Int(Int8(bitPattern: info.txPower))
        device?.maxTxPower = Int(info.maxTxPower)
        device?.shareLocation = info.advertLocationPolicy != 0
        device?.manualAddContacts = info.manualAddContacts & 1 == 1
        device?.telemetryModes = info.telemetryModes
        device?.multiAcks = info.multiAcks
    }

    public enum Change: Sendable, Equatable {
        case airtimeLimit(percent: Int)
        case locationSharing(Bool)
        case transmitPower(dBm: Int)
        case autoAddAll
        /// Types: companions, repeaters, rooms, sensors; nil hops = no limit.
        case autoAdd(types: [String], upToHops: Int?)
        /// When the contact list is full: replace the oldest non-favourite (true) or stop adding (false).
        case replaceOldestWhenFull(Bool)
        case pathHashSize(bytes: Int)
        /// nil = none.
        case defaultRegion(String?)
    }

    /// Applies one confirmed change and reads it back. Changes the radio: only call on the user's Apply + confirm.
    public func apply(_ change: Change) {
        apply([change])
    }

    /// Applies confirmed changes one after another, each from the values read back after the previous one
    /// (SET_OTHER_PARAMS carries several options at once, so they must not be prepared from stale values).
    public func apply(_ changes: [Change]) {
        settingsMessage = nil
        guard connection.isConnected, let d = device else { return }
        for change in changes {
            if let feature = feature(of: change), !capabilities.supports(feature) {
                settingsMessage = "\(feature.label) needs firmware \(feature.requirement.release) or later"
                return
            }
            if case .transmitPower(let dBm) = change, let max = d.maxTxPower, dBm < -9 || dBm > max {
                settingsMessage = "transmit power must be between -9 and \(max) dBm"
                return
            }
        }
        run { store in
            do {
                for change in changes { try await store.applyNow(change) }
            } catch {
                store.settingsMessage = "the radio did not accept the change: \(error)"
            }
        }
    }

    private func applyNow(_ change: Change) async throws {
        guard let d = device else { return }
        let manual: UInt8 = d.manualAddContacts == true ? 1 : 0
        let location: UInt8 = d.shareLocation == true ? 1 : 0
        let store = self
        switch change {
        case .airtimeLimit(let percent):
            // limit = 1 / (1 + factor) (Dispatcher.cpp:42)
            let factor = 100.0 / Double(percent) - 1
            try await store.client.applySetting(.setTuningParams(rxDelay: store.settingsReport?.rxDelay ?? 0, airtimeFactor: factor))
            guard store.capabilities.supports(.airtimeLimit) else { break }  // cannot be read back before 1.7.3
            let tuning = try await store.client.readTuning()
            store.settingsReport?.rxDelay = tuning.rxDelay
            store.settingsReport?.airtimeFactor = tuning.airtimeFactor
        case .locationSharing(let on):
            try await store.client.applySetting(.setOtherParams(
                manualAdd: manual, telemetry: d.telemetryModes, advertLocationPolicy: on ? 1 : 0, multiAcks: d.multiAcks))
            store.applySelfInfo(try await store.client.readSelfInfo())
        case .transmitPower(let dBm):
            try await store.client.applySetting(.setTxPower(dBm: Int8(dBm)))
            store.applySelfInfo(try await store.client.readSelfInfo())
        case .autoAddAll:
            try await store.client.applySetting(.setOtherParams(
                manualAdd: 0, telemetry: d.telemetryModes, advertLocationPolicy: location, multiAcks: d.multiAcks))
            store.applySelfInfo(try await store.client.readSelfInfo())
        case .autoAdd(let types, let hops):
            // Bits: 1 companions, 2 repeaters, 3 rooms, 4 sensors (MyMesh.cpp:147-151); max hops N = up to N-1 hops.
            let bits: [String: UInt8] = ["companions": 1 << 1, "repeaters": 1 << 2, "rooms": 1 << 3, "sensors": 1 << 4]
            // Bit 0 (replace the oldest when full) is a separate choice: keep what the radio has.
            let config = types.compactMap { bits[$0] }.reduce(0, |) | ((store.settingsReport?.autoAddConfig ?? 0) & 1)
            try await store.client.applySetting(.setOtherParams(
                manualAdd: 1, telemetry: d.telemetryModes, advertLocationPolicy: location, multiAcks: d.multiAcks))
            try await store.client.applySetting(.setAutoAddConfig(config: config, maxHops: hops.map { UInt8(min($0 + 1, 64)) } ?? 0))
            store.applySelfInfo(try await store.client.readSelfInfo())
            let autoAdd = try await store.client.readAutoAdd()
            store.settingsReport?.autoAddConfig = autoAdd.config
            store.settingsReport?.autoAddMaxHops = autoAdd.maxHops
        case .replaceOldestWhenFull(let on):
            // Bit 0 of autoadd_config (MyMesh.cpp:145-147, 335-337); types and max hops stay as read.
            let config = ((store.settingsReport?.autoAddConfig ?? 0) & ~1) | (on ? 1 : 0)
            try await store.client.applySetting(.setAutoAddConfig(config: config, maxHops: store.settingsReport?.autoAddMaxHops ?? 0))
            let autoAdd = try await store.client.readAutoAdd()
            store.settingsReport?.autoAddConfig = autoAdd.config
            store.settingsReport?.autoAddMaxHops = autoAdd.maxHops
        case .defaultRegion(let name):
            let region = name.map(RegionScope.normalize).flatMap { $0.isEmpty ? nil : $0 }
            try await store.client.applySetting(.setDefaultFloodScope(name: region, key: region.map(RegionScope.key)))
            store.settingsReport?.defaultScope = try await store.client.readDefaultRegion()
        case .pathHashSize(let bytes):
            try await store.client.applySetting(.setPathHashMode(UInt8(bytes - 1)))
            let info = try await store.client.readDeviceInfo()
            store.device?.pathHashSize = info.pathHashMode.map { Int($0) + 1 }
        }
    }

    /// Whether the radio replaces the oldest non-favourite contact when its list is full (autoadd_config bit 0).
    public var replacesOldest: Bool { (settingsReport?.autoAddConfig ?? 0) & 1 == 1 }

    /// What the connected radio's firmware supports.
    public var capabilities: Capabilities { device?.capabilities ?? Capabilities(protocolVersion: Capabilities.minimum) }

    /// The feature a change needs, for refusing it on older firmware.
    private func feature(of change: Change) -> Capabilities.Feature? {
        switch change {
        case .locationSharing, .autoAddAll: .locationAndAutoAddMode
        case .autoAdd, .replaceOldestWhenFull: .discoveryAndStats
        case .pathHashSize: .pathHashSize
        case .defaultRegion: .defaultRegion
        case .airtimeLimit, .transmitPower: nil
        }
    }


    /// Reads the settings not already known from the startup. Local queries, nothing changes on the radio.
    public func readRadioSettings() {
        run { store in store.settingsReport = try await store.client.readSettings(store.capabilities) }
    }

    /// `(setting, value, advice)`: advice is `ok`, `suggest …: why`, `note: …` or empty.
    public func radioSettingsLines() -> [(setting: String, value: String, advice: String)] {
        guard let d = device else { return [] }
        var lines: [(String, String, String)] = []
        let preset = RadioParameters.euUKNarrow
        if let r = d.radio {
            lines.append(("frequency", String(format: "%.3f MHz", Double(r.frequencyKHz) / 1000),
                          r.frequencyKHz == preset.frequencyKHz ? "ok" : "suggest 869.618 MHz: the EU/UK Narrow preset used by the mesh"))
            lines.append(("bandwidth", String(format: "%.1f kHz", Double(r.bandwidthHz) / 1000),
                          r.bandwidthHz == preset.bandwidthHz ? "ok" : "suggest 62.5 kHz: the EU/UK Narrow preset"))
            lines.append(("spreading factor", "\(r.spreadingFactor)", r.spreadingFactor == preset.spreadingFactor ? "ok" : "suggest 8: the EU/UK Narrow preset"))
            lines.append(("coding rate", "4/\(r.codingRate)", ""))
        }
        if let tx = d.txPower { lines.append(("transmit power", "\(tx) dBm", d.maxTxPower.map { "max \($0)" } ?? "")) }
        if let factor = settingsReport?.airtimeFactor {
            let limit = 100 / (1 + factor)
            let inBand = d.radio.map { r in
                Double(r.frequencyKHz) - Double(r.bandwidthHz) / 2000 >= 869_400 && Double(r.frequencyKHz) + Double(r.bandwidthHz) / 2000 <= 869_650
            } ?? false
            lines.append(("airtime limit", String(format: "%.0f%%", limit),
                          !inBand ? "" : limit <= 10.0001 ? "ok" : "suggest 10%: the EU duty-cycle limit for 869.4-869.65 MHz"))
        }
        if let size = d.pathHashSize {
            // MeshCore Italia: 2 bytes for most networks (www.meshcoreitalia.it/2026/06/12/path-hash/).
            let advice = size == 2 ? "ok" : size == 1
                ? "note: MeshCore Italia recommends 2 bytes for most networks (repeaters need firmware 1.14+)"
                : "note: meant for very large networks (at most 21 hops)"
            lines.append(("path hash size", "\(size) byte\(size == 1 ? "" : "s")", advice))
        }
        if let manual = d.manualAddContacts {
            var value = "all types"
            if manual, let config = settingsReport?.autoAddConfig, let hops = settingsReport?.autoAddMaxHops {
                let kinds = [(1, "companions"), (2, "repeaters"), (3, "rooms"), (4, "sensors")].filter { (config >> $0.0) & 1 == 1 }.map(\.1)
                value = kinds.isEmpty ? "none (manual)" : kinds.joined(separator: ", ") + (hops > 0 ? ", up to \(hops - 1) hops" : "")
            } else if manual {
                value = "manual"
            }
            if replacesOldest { value += ", replace the oldest when full" }
            lines.append(("auto-add contacts", value, ""))
        }
        if let max = d.maxContacts, max > 0 {
            let full = Double(contacts.count) >= Double(max) * 0.9 && !replacesOldest
            lines.append(("contacts", "\(contacts.count) of \(max)", full ? "suggest replacing the oldest when full: the list is full" : ""))
        }
        if let share = d.shareLocation {
            lines.append(("location sharing", share ? "on" : "off", share ? "note: your adverts include your position" : "ok"))
        }
        if let s = settingsReport, capabilities.supports(.defaultRegion) {
            var advice = ""
            if let best = suggestedRegion(), RegionScope.normalize(s.defaultScope ?? "") != best.name {
                advice = "suggest \(best.name): \(best.matched) of \(best.total) region-scoped packets heard use it"
            }
            lines.append(("default region", s.defaultScope.map(RegionScope.normalize) ?? "none", advice))
        }
        if let mv = settingsReport?.batteryMillivolts {
            lines.append(("battery", String(format: "%.2f V", Double(mv) / 1000), ""))
        }
        return lines
    }

    /// Region-scoped packets heard since connecting: payload type, payload, first transport code.
    private var scopedPacketsHeard: [(type: UInt8, payload: Data, code: UInt16)] {
        heardPackets.compactMap { entry in
            guard let p = try? FrameCodec.decodePacket(entry.raw), let code = p.transportCodes?.first else { return nil }
            return (p.payloadType, p.payload, code)
        }
    }

    /// How many region-scoped packets heard carry `name`'s code.
    public func regionCheck(_ name: String) -> (matched: Int, total: Int) {
        let key = RegionScope.key(name)
        let scoped = scopedPacketsHeard
        let matched = scoped.filter { RegionScope.code(key: key, payloadType: $0.type, payload: $0.payload) == $0.code }.count
        return (matched, scoped.count)
    }

    /// The community region (MeshCore Italia codes) that most region-scoped packets heard use, if any.
    public func suggestedRegion() -> (name: String, matched: Int, total: Int)? {
        RegionScope.italianRegions.map { name -> (String, Int, Int) in let r = regionCheck(name); return (name, r.matched, r.total) }
            .filter { $0.1 > 0 }
            .max { ($0.1, $1.0) < ($1.1, $0.0) }
            .map { (name: $0.0, matched: $0.1, total: $0.2) }
    }
}
