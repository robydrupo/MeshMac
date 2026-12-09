import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Channel regions

    public static let channelRegionNeedsFirmware = "a channel region needs companion firmware 1.15 or later"

    /// Sets a channel's own region (nil = none: the radio's default region). Nothing is sent to the radio now.
    public func setChannelRegion(_ name: String, region: String?) {
        guard let slot = channels.first(where: { $0.name == name })?.index else { return }
        if region != nil, !capabilities.supports(.defaultRegion) {
            lastError = Self.channelRegionNeedsFirmware
            return
        }
        let normalized = region.map(RegionScope.normalize)
        channelRegions[slot] = normalized?.isEmpty == false ? normalized : nil
        saveHistory()
    }

    /// Sends in a channel. With a region of its own, the radio gets that region as a temporary override just for
    /// this message (MyMesh.cpp:1978-1985), cleared right after; the radio's default region is never changed.
    func sendInChannel(_ index: UInt8, text: String, timestamp: UInt32) async throws {
        guard let region = channelRegions[index], capabilities.supports(.defaultRegion) else {
            try await client.sendChannelText(channel: index, text: text, timestamp: timestamp)
            return
        }
        try await client.setFloodScope(key: RegionScope.key(region))
        do {
            try await client.sendChannelText(channel: index, text: text, timestamp: timestamp)
        } catch {
            // If the link is gone this fails too: the next connection clears the override.
            try? await client.setFloodScope(key: nil)
            throw error
        }
        try await client.setFloodScope(key: nil)
    }

    // MARK: Adding and removing channels (the UI confirms first; nothing is transmitted)


    /// Joins a channel: `#name` derives its key from the name; any other name needs the key someone shared
    /// (32 hex characters).
    public func addChannel(_ name: String, key: String? = nil) {
        var name = name.trimmingCharacters(in: .whitespaces)
        // Other apps lowercase hashtag names: "#Ciclismo" must land in the same channel as "#ciclismo".
        if name.hasPrefix("#") { name = name.lowercased() }
        if let key {
            guard let secret = Self.channelKey(key) else {
                settingsMessage = "a channel key is 32 hexadecimal characters"
                return
            }
            writeChannel(name, secret: secret)
        } else if name.hasPrefix("#"), name.count > 1 {
            writeChannel(name, secret: ChannelCrypto.hashtagSecret(name))
        } else {
            settingsMessage = "a private channel needs its key; names starting with # need none"
        }
    }

    /// Creates a private channel with a new random key (shown afterwards so it can be shared).
    public func createChannel(_ name: String) {
        var generator = SystemRandomNumberGenerator()
        writeChannel(name.trimmingCharacters(in: .whitespaces),
                     secret: Data((0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }))
    }

    /// Frees a channel's slot (empty name, zero key). Public (slot 0) stays.
    public func removeChannel(_ name: String) {
        guard let slot = channels.first(where: { $0.name == name })?.index, slot != 0 else { return }
        settingsMessage = nil
        run { store in
            try await store.client.setChannel(slot, name: "", secret: Data(repeating: 0, count: 16))
            try await store.readChannel(slot)
        }
    }

    /// The key a channel uses, as 32 hex characters, to share it. Shown only on request; never stored.
    public func channelKeyText(_ slot: UInt8) -> String? {
        channelSecrets[slot].map { $0.hexString }
    }

    /// Longest channel name the radio keeps (32-byte field, NUL included).
    public static let maxChannelNameBytes = 31

    func writeChannel(_ name: String, secret: Data) {
        if let existing = channels.first(where: { $0.name == name }) {
            settingsMessage = "channel \(name) is already in slot \(existing.index)"
            return
        }
        guard !name.isEmpty, name.utf8.count <= Self.maxChannelNameBytes else {
            settingsMessage = "a channel name is 1 to \(Self.maxChannelNameBytes) bytes"
            return
        }
        guard let slot = (1..<max(channelSlotCount, 1)).first(where: { index in !channels.contains { $0.index == index } }) else {
            settingsMessage = "no free channel slot: remove a channel first"
            return
        }
        settingsMessage = nil
        run { store in
            try await store.client.setChannel(slot, name: name, secret: secret)
            try await store.readChannel(slot)
        }
    }

    /// Reads one slot back after a change (an empty name = free).
    private func readChannel(_ slot: UInt8) async throws {
        let (name, secret) = try await client.getChannel(slot)
        channels.removeAll { $0.index == slot }
        channelSecrets[slot] = nil
        if !name.isEmpty {
            channels.append(ChannelSlot(index: slot, name: name))
            channels.sort { $0.index < $1.index }
            channelSecrets[slot] = secret
        }
        matchChatsToChannels(slots: [slot])
    }

    static func channelKey(_ text: String) -> Data? {
        Data(hex: text.filter { !$0.isWhitespace }).flatMap { $0.count == 16 ? $0 : nil }
    }
}
