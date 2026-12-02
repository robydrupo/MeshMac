import CryptoKit
import Foundation
import Testing
@testable import MeshStore

struct FixedKey: HistoryKeyProvider {
    let value: SymmetricKey
    func key() throws -> SymmetricKey { value }
}

@Suite struct HistoryStorageTests {
    let snapshot = HistorySnapshot(
        messages: [.init(chat: "contact:Giulia", sender: "Giulia", text: "ciao segreto", status: nil,
                         sentAt: Date(timeIntervalSince1970: 1_767_225_600), receivedAt: Date(timeIntervalSince1970: 1_767_225_601))],
        keptChannels: [3])

    func tempURL() -> URL { FileManager.default.temporaryDirectory.appending(path: "meshmac-test-\(UUID().uuidString)/history.bin") }

    @Test func roundTrip() {
        let storage = EncryptedFileHistoryStorage(url: tempURL(), keyProvider: FixedKey(value: SymmetricKey(size: .bits256)))
        storage.save(snapshot)
        #expect(storage.load() == snapshot)
    }

    /// The file on disk must not contain the text or the names in clear.
    @Test func fileIsEncrypted() throws {
        let url = tempURL()
        EncryptedFileHistoryStorage(url: url, keyProvider: FixedKey(value: SymmetricKey(size: .bits256))).save(snapshot)
        let bytes = try Data(contentsOf: url)
        #expect(bytes.range(of: Data("ciao segreto".utf8)) == nil)
        #expect(bytes.range(of: Data("Giulia".utf8)) == nil)
    }

    @Test func wrongKeyCannotRead() {
        let url = tempURL()
        EncryptedFileHistoryStorage(url: url, keyProvider: FixedKey(value: SymmetricKey(size: .bits256))).save(snapshot)
        let other = EncryptedFileHistoryStorage(url: url, keyProvider: FixedKey(value: SymmetricKey(size: .bits256)))
        #expect(other.load() == nil)
    }
}
