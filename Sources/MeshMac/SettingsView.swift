import MeshCoreKit
import MeshStore
import SwiftUI

/// MeshMac → Settings… (⌘,): the radio's settings in tabs, edited in place. Nothing is sent until Apply… and the
/// confirmation; then each change is sent and read back (CLAUDE.md).
struct SettingsView: View {
    let store: MeshStore

    var body: some View {
        Group {
            if store.connection.isConnected {
                SettingsTabs(store: store)
            } else {
                ContentUnavailableView("No radio connected", systemImage: "antenna.radiowaves.left.and.right.slash",
                                       description: Text("Connect to your radio to see and change its settings."))
                    .frame(width: 520, height: 300)
            }
        }
    }
}

private struct SettingsTabs: View {
    let store: MeshStore
    @State private var form = SettingsForm()
    @State private var loaded = SettingsForm()
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                radioTab.tabItem { Label("Radio", systemImage: "antenna.radiowaves.left.and.right") }
                contactsTab.tabItem { Label("Contacts", systemImage: "person.2") }
                privacyTab.tabItem { Label("Privacy", systemImage: "lock") }
                advancedTab.tabItem { Label("Advanced", systemImage: "gearshape.2") }
            }
            Divider()
            HStack {
                if let message = store.settingsMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).lineLimit(2)
                } else if !changes.isEmpty {
                    Text("\(changes.count) unsaved change\(changes.count == 1 ? "" : "s")").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Revert") { form = loaded }.disabled(changes.isEmpty)
                Button("Apply…") { confirm = true }.keyboardShortcut(.defaultAction).disabled(changes.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 560, height: 480)
        .onAppear {
            store.readRadioSettings()
            reload()
        }
        .onChange(of: store.settingsReport) { _, _ in reload() }
        .onChange(of: store.device) { _, _ in reload() }
        .confirmationDialog("Change these settings on the radio?", isPresented: $confirm) {
            Button("Change \(changes.count == 1 ? "it" : "them")") {
                store.apply(changes.map(\.change))  // one after another, each from fresh read-back values
            }
        } message: {
            Text(changes.map(\.text).joined(separator: "\n") + "\n\nThe radio saves them and the app reads them back.")
        }
    }

    private func reload() {
        let fresh = SettingsForm(store: store)
        // Keep edits the user has not applied; refresh everything else.
        if form == loaded { form = fresh }
        loaded = fresh
    }

    private var changes: [(change: MeshStore.Change, text: String)] { form.changes(from: loaded) }

    private func advice(_ setting: String) -> String? {
        store.radioSettingsLines().first { $0.setting == setting }?.advice
    }

    // MARK: Tabs

    private var radioTab: some View {
        Form {
            Section {
                LabeledContent("Radio", value: store.device?.name ?? "—")
                if let model = store.device?.model { LabeledContent("Model", value: model) }
                if let line = store.radioSettingsLines().first(where: { $0.setting == "battery" }) {
                    LabeledContent("Battery", value: line.value)
                }
            }
            Section("LoRa") {
                ForEach(["frequency", "bandwidth", "spreading factor", "coding rate"], id: \.self) { setting in
                    if let line = store.radioSettingsLines().first(where: { $0.setting == setting }) {
                        LabeledContent(setting.capitalized) {
                            HStack { Text(line.value).monospacedDigit(); AdviceBadge(text: line.advice) }
                        }
                    }
                }
                Text("Frequency, bandwidth and spreading factor must match your mesh; they are not editable here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Transmit") {
                Stepper(value: $form.power, in: -9...(store.device?.maxTxPower ?? 22)) {
                    LabeledContent("Transmit power", value: "\(form.power) dBm")
                }
                if !store.capabilities.supports(.airtimeLimit) {
                    NeedsFirmware(feature: .airtimeLimit)
                } else {
                Picker("Airtime limit", selection: $form.airtimePercent) {
                    Text("10% (EU limit, 869.4-869.65 MHz)").tag(10)
                    Text("25%").tag(25)
                    Text("50% (firmware default)").tag(50)
                }
                AdviceBadge(text: advice("airtime limit"))
                }
            }
            Section {
                LabeledContent("Firmware", value: "protocol \(store.capabilities.protocolVersion)")
            }
        }
        .formStyle(.grouped)
    }

    private var contactsTab: some View {
        Form {
            Section {
                if let line = store.radioSettingsLines().first(where: { $0.setting == "contacts" }) {
                    LabeledContent("Contacts on the radio") { HStack { Text(line.value).monospacedDigit(); AdviceBadge(text: line.advice) } }
                }
            }
            Section("Add new nodes automatically") {
                if !store.capabilities.supports(.locationAndAutoAddMode) {
                    NeedsFirmware(feature: .locationAndAutoAddMode)
                } else {
                Picker("Auto-add", selection: $form.nearbyOnly) {
                    Text("All nodes heard (every type, any distance)").tag(false)
                    Text("Only selected types, nearby").tag(true)
                }
                .pickerStyle(.radioGroup)
                if form.nearbyOnly && !store.capabilities.supports(.discoveryAndStats) {
                    NeedsFirmware(feature: .discoveryAndStats)
                } else if form.nearbyOnly {
                    ForEach(["companions", "repeaters", "rooms", "sensors"], id: \.self) { kind in
                        Toggle(kind.capitalized, isOn: Binding(
                            get: { form.types.contains(kind) },
                            set: { if $0 { form.types.insert(kind) } else { form.types.remove(kind) } }))
                    }
                    Stepper("Up to \(form.hops) hop\(form.hops == 1 ? "" : "s") away", value: $form.hops, in: 0...20)
                }
                }
            }
            Section("When the list is full") {
                if !store.capabilities.supports(.discoveryAndStats) {
                    NeedsFirmware(feature: .discoveryAndStats)
                } else {
                    Picker("When full", selection: $form.replaceOldest) {
                        Text("Replace the contact heard from longest ago").tag(true)
                        Text("Stop adding new nodes").tag(false)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    Text("The radio never removes contacts just because they went quiet. With replace on, a node advertising now takes the place of the one heard from longest ago.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var privacyTab: some View {
        Form {
            Section {
                if !store.capabilities.supports(.locationAndAutoAddMode) { NeedsFirmware(feature: .locationAndAutoAddMode) }
                Toggle("Include my position in my adverts", isOn: $form.share)
                    .disabled(!store.capabilities.supports(.locationAndAutoAddMode))
                Text("When on, anyone who hears your adverts can see where your radio is. Off is recommended.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var advancedTab: some View {
        Form {
            Section("Repeater IDs (path hash size)") {
                if !store.capabilities.supports(.pathHashSize) {
                    NeedsFirmware(feature: .pathHashSize)
                } else {
                Picker("Size", selection: $form.hashSize) {
                    Text("1 byte (works with every repeater)").tag(1)
                    Text("2 bytes (fewer shared IDs; repeaters need 1.14+)").tag(2)
                    Text("3 bytes (very large networks)").tag(3)
                }
                .pickerStyle(.radioGroup)
                AdviceBadge(text: advice("path hash size"))
                }
            }
            Section("Default region (flood scope)") {
                if !store.capabilities.supports(.defaultRegion) {
                    NeedsFirmware(feature: .defaultRegion)
                } else {
                HStack {
                    TextField("e.g. it-laz (empty = none)", text: $form.region)
                    Menu("MeshCore Italia") {
                        ForEach(RegionScope.italianRegions, id: \.self) { code in Button(code) { form.region = code } }
                    }
                    .fixedSize()
                }
                let normalized = RegionScope.normalize(form.region)
                if !normalized.isEmpty {
                    let check = store.regionCheck(normalized)
                    Text(check.total == 0 ? "No region-scoped packets heard yet to check it against."
                         : "\(check.matched) of \(check.total) region-scoped packets heard use \(normalized).")
                        .font(.caption).foregroundStyle(check.matched > 0 ? .green : .secondary)
                }
                if let best = store.suggestedRegion(), RegionScope.normalize(form.region) != best.name {
                    Button("Use \(best.name) (\(best.matched) of \(best.total) packets heard)") { form.region = best.name }
                        .buttonStyle(.link)
                }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// A feature the radio's firmware does not support yet.
private struct NeedsFirmware: View {
    let feature: Capabilities.Feature

    var body: some View {
        Label("Needs companion firmware \(feature.requirement.release) or later", systemImage: "arrow.up.circle")
            .foregroundStyle(.secondary)
    }
}

/// "ok", "suggest …" or "note: …" next to a value.
private struct AdviceBadge: View {
    let text: String?

    var body: some View {
        if let text, !text.isEmpty {
            if text == "ok" {
                Label("ok", systemImage: "checkmark.circle.fill").foregroundStyle(.green).labelStyle(.titleAndIcon)
            } else if text.hasPrefix("suggest") {
                Label(text, systemImage: "lightbulb.fill").foregroundStyle(.orange).font(.caption)
            } else {
                Label(text, systemImage: "info.circle").foregroundStyle(.secondary).font(.caption)
            }
        }
    }
}

/// The editable values, as shown in the form.
private struct SettingsForm: Equatable {
    var power = 10
    var airtimePercent = 50
    var share = false
    var nearbyOnly = false
    var types: Set<String> = ["companions", "repeaters"]
    var hops = 2
    var replaceOldest = false
    var hashSize = 1
    var region = ""

    init() {}

    @MainActor init(store: MeshStore) {
        let d = store.device
        power = d?.txPower ?? 10
        share = d?.shareLocation ?? false
        nearbyOnly = d?.manualAddContacts ?? false
        hashSize = d?.pathHashSize ?? 1
        if let s = store.settingsReport {
            if let factor = s.airtimeFactor {
                let limit = 100 / (1 + factor)
                airtimePercent = [10, 25, 50].min { abs(Double($0) - limit) < abs(Double($1) - limit) } ?? 50
            }
            if let config = s.autoAddConfig {
                let kinds = [(1, "companions"), (2, "repeaters"), (3, "rooms"), (4, "sensors")]
                let set = Set(kinds.filter { (config >> $0.0) & 1 == 1 }.map(\.1))
                if !set.isEmpty { types = set }
            }
            if let maxHops = s.autoAddMaxHops, maxHops > 0 { hops = Int(maxHops) - 1 }
            replaceOldest = (s.autoAddConfig ?? 0) & 1 == 1
            region = s.defaultScope.map(RegionScope.normalize) ?? ""
        }
    }

    func changes(from old: SettingsForm) -> [(change: MeshStore.Change, text: String)] {
        var list: [(MeshStore.Change, String)] = []
        if power != old.power { list.append((.transmitPower(dBm: power), "Transmit power: \(power) dBm")) }
        if airtimePercent != old.airtimePercent { list.append((.airtimeLimit(percent: airtimePercent), "Airtime limit: \(airtimePercent)%")) }
        if share != old.share { list.append((.locationSharing(share), "Location sharing: \(share ? "on" : "off")")) }
        if nearbyOnly != old.nearbyOnly || (nearbyOnly && (types != old.types || hops != old.hops)) {
            list.append(nearbyOnly
                ? (.autoAdd(types: types.sorted(), upToHops: hops), "Auto-add: \(types.sorted().joined(separator: ", ")), up to \(hops) hops")
                : (.autoAddAll, "Auto-add: all nodes heard"))
        }
        if replaceOldest != old.replaceOldest {
            list.append((.replaceOldestWhenFull(replaceOldest),
                         "When the contact list is full: \(replaceOldest ? "replace the oldest" : "stop adding")"))
        }
        if hashSize != old.hashSize { list.append((.pathHashSize(bytes: hashSize), "Path hash size: \(hashSize) byte\(hashSize == 1 ? "" : "s")")) }
        let newRegion = RegionScope.normalize(region)
        if newRegion != RegionScope.normalize(old.region) {
            list.append((.defaultRegion(newRegion.isEmpty ? nil : newRegion), "Default region: \(newRegion.isEmpty ? "none" : newRegion)"))
        }
        return list.map { (change: $0.0, text: $0.1) }
    }
}
