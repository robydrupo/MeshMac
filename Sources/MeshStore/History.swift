import CryptoKit
import Foundation
import Security

/// What the chat history keeps on disk (privacy exception in CLAUDE.md): messages only, never packets, paths,
/// positions, keys or contacts.
public struct HistorySnapshot: Codable, Sendable, Equatable {
    public struct Message: Codable, Sendable, Equatable {
        /// `contact:<name>` or `channel:<slot>`.
        public var chat: String
        /// nil for my messages.
        public var sender: String?
        public var text: String
        /// For my messages: `sent`, `delivered` or `not sent: <reason>`.
        public var status: String?
        public var sentAt: Date?
        public var receivedAt: Date?
        /// Reactions under this message (absent in files written before reactions existed).
        public var reactions: [Reaction]?

        public init(
            chat: String, sender: String?, text: String, status: String?, sentAt: Date?, receivedAt: Date?,
            reactions: [Reaction]? = nil
        ) {
            self.chat = chat
            self.sender = sender
            self.text = text
            self.status = status
            self.sentAt = sentAt
            self.receivedAt = receivedAt
            self.reactions = reactions
        }
    }

    /// An emoji and who sent it (nil = me).
    public struct Reaction: Codable, Sendable, Equatable {
        public var emoji: String
        public var sender: String?
    }

    public var messages: [Message]
    /// Channel slots marked "keep history".
    public var keptChannels: [UInt8]
    /// The channel name each slot's messages belong to (slot number as text), so a slot that later holds a
    /// different channel does not show them. Absent in files written before it existed.
    public var channelNames: [String: String]?
    /// Each channel's own region (slot number as text → region name without "#"), for my messages there.
    /// Absent in files written before it existed.
    public var channelRegions: [String: String]?

    public init(messages: [Message] = [], keptChannels: [UInt8] = [], channelNames: [String: String]? = nil,
                channelRegions: [String: String]? = nil) {
        self.messages = messages
        self.keptChannels = keptChannels
        self.channelNames = channelNames
        self.channelRegions = channelRegions
    }
}

/// Where the history lives.
public protocol HistoryStorage: AnyObject, Sendable {
    func load() -> HistorySnapshot?
    func save(_ snapshot: HistorySnapshot)
}

/// For tests: survives a "restart" (a new Store) within one process, never touches the disk.
public final class InMemoryHistoryStorage: HistoryStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: HistorySnapshot?
    public init() {}
    public func load() -> HistorySnapshot? { lock.withLock { snapshot } }
    public func save(_ snapshot: HistorySnapshot) { lock.withLock { self.snapshot = snapshot } }
}

/// Provides the key that encrypts the history file.
public protocol HistoryKeyProvider: Sendable {
    func key() throws -> SymmetricKey
}

/// A 256-bit key kept in the macOS Keychain (created on first use), so the file is unreadable without it.
public struct KeychainHistoryKey: HistoryKeyProvider {
    private let service = "MeshMac.history"
    private let account = "history-key"

    public init() {}

    public func key() throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
            return SymmetricKey(data: data)
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: account, kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw HistoryError.keychain(status) }
        return key
    }
}

public enum HistoryError: Error, Equatable {
    case keychain(OSStatus)
}

/// The history as one AES-GCM encrypted file (JSON inside). Local only.
public final class EncryptedFileHistoryStorage: HistoryStorage, @unchecked Sendable {
    private let url: URL
    private let keyProvider: HistoryKeyProvider
    private let lock = NSLock()

    public init(url: URL, keyProvider: HistoryKeyProvider = KeychainHistoryKey()) {
        self.url = url
        self.keyProvider = keyProvider
    }

    /// `~/Library/Application Support/MeshMac/history.bin`
    public static func defaultURL() -> URL {
        URL.applicationSupportDirectory.appending(path: "MeshMac/history.bin")
    }

    public func load() -> HistorySnapshot? {
        lock.withLock {
            guard let sealed = try? Data(contentsOf: url), let key = try? keyProvider.key(),
                  let box = try? AES.GCM.SealedBox(combined: sealed), let json = try? AES.GCM.open(box, using: key)
            else { return nil }
            return try? JSONDecoder().decode(HistorySnapshot.self, from: json)
        }
    }

    public func save(_ snapshot: HistorySnapshot) {
        lock.withLock {
            guard let key = try? keyProvider.key(), let json = try? JSONEncoder().encode(snapshot),
                  let sealed = try? AES.GCM.seal(json, using: key).combined
            else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? sealed.write(to: url, options: [.atomic, .completeFileProtection])
        }
    }
}
