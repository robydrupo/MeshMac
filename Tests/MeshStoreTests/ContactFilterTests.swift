import Foundation
import MeshCoreKit
import Testing
@testable import MeshStore

@MainActor
@Suite struct ContactFilterTests {
    /// A store whose contacts are set directly (no radio needed).
    func store(_ contacts: [(String, ContactType)]) -> MeshStore {
        let store = MeshStore(client: MeshCoreClient(transport: NoTransport()))
        store.setContactsForTesting(contacts.map {
            Contact(publicKey: Data($0.0.utf8), name: $0.0, type: $0.1, routeHops: nil)
        })
        return store
    }

    @Test func filtersByNameIgnoringCaseAndAccents() {
        let s = store([("XX-ABC-YY Monte Faro", .repeater), ("Città Base", .companion), ("Rocca", .repeater)])
        #expect(s.contacts(matching: "faro", type: nil).map(\.name) == ["XX-ABC-YY Monte Faro"])
        #expect(s.contacts(matching: "citta", type: nil).map(\.name) == ["Città Base"])
        #expect(s.contacts(matching: "", type: nil).count == 3)
    }

    @Test func filtersRouteChoicesByName() {
        let s = store([("XX-ABC-YY Monte Faro", .repeater), ("Città Sala", .room), ("Rocca", .repeater), ("Giulia", .companion)])
        #expect(s.pingRouteChoices(matching: "faro").map(\.name) == ["XX-ABC-YY Monte Faro"])
        #expect(s.pingRouteChoices(matching: " CITTA ").map(\.name) == ["Città Sala"])
        #expect(s.pingRouteChoices(matching: "giulia").isEmpty)
        #expect(s.pingRouteChoices(matching: "").map(\.name) == ["Città Sala", "Rocca", "XX-ABC-YY Monte Faro"])
    }

    @Test func filtersByType() {
        let s = store([("Rocca", .repeater), ("Giulia", .companion), ("Colle", .repeater), ("Sala", .room)])
        #expect(s.contacts(matching: "", type: .repeater).map(\.name) == ["Colle", "Rocca"])
        #expect(s.contacts(matching: "o", type: .repeater).map(\.name) == ["Colle", "Rocca"])
        #expect(s.contactTypeCounts.map { "\($0.type.rawValue) \($0.count)" } == ["companion 1", "repeater 2", "room 1"])
    }
}

/// A transport that never connects (for tests that need a store but no radio).
final class NoTransport: Transport, @unchecked Sendable {
    let events: AsyncStream<TransportEvent>
    init() { (events, _) = AsyncStream.makeStream(of: TransportEvent.self) }
    func startScan() {}
    func stopScan() {}
    func connect(name: String) async throws { throw TransportError.notConnected }
    func disconnect() {}
    func send(_ frame: Data) async throws { throw TransportError.notConnected }
}
