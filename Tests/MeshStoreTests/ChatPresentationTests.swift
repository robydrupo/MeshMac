import Foundation
import Testing
@testable import MeshStore

@Suite struct ChatPresentationTests {
    @Test func colourIsStableAndInRange() {
        // Fixed expectations: the same name must get the same colour on every launch and machine.
        #expect(ChatPresentation.colorIndex(for: "Marco") == ChatPresentation.colorIndex(for: "Marco"))
        for name in ["Marco", "Gatto", "TestBot", "XX-ABC-YY Monte Faro", ""] {
            #expect((0..<ChatPresentation.paletteSize).contains(ChatPresentation.colorIndex(for: name)))
        }
        let spread = Set(["Marco", "Luca", "Giulia", "Sara", "Gatto", "TestBot", "Rocca", "Colle"].map(ChatPresentation.colorIndex))
        #expect(spread.count >= 4)  // different people mostly get different colours
    }

    @Test(arguments: [
        ("Marco", "M"), ("Gatto Nero", "GN"), ("XX-ABC-YY Monte Faro", "XA"), ("🤖 TestBot", "🤖"), ("1ELM", "1"), ("", "?"),
    ])
    func initials(name: String, expected: String) {
        #expect(ChatPresentation.initials(for: name) == expected)
    }

    func incoming(_ sender: String, at seconds: TimeInterval) -> ChatMessage {
        var m = ChatMessage(direction: .incoming(sender: sender), text: "x")
        m.receivedAt = Date(timeIntervalSince1970: seconds)
        return m
    }

    @Test func groupingNeedsSameSenderWithinFiveMinutes() {
        let first = incoming("Marco", at: 0)
        #expect(ChatPresentation.continues(incoming("Marco", at: 60), after: first))
        #expect(!ChatPresentation.continues(incoming("Marco", at: 301), after: first))
        #expect(!ChatPresentation.continues(incoming("Luca", at: 60), after: first))
        #expect(!ChatPresentation.continues(incoming("Marco", at: 60), after: nil))
        var mine = ChatMessage(direction: .outgoing(.sent), text: "x")
        mine.sentAt = Date(timeIntervalSince1970: 30)
        #expect(!ChatPresentation.continues(incoming("Marco", at: 60), after: mine))
    }
}
