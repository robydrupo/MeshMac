import Foundation
@testable import MeshCoreKit
import Testing

/// The diagnostic log names frames by type and size, and never carries their content (CLAUDE.md, privacy).
struct DiagnosticsTests {
    @Test func outgoingFrameIsTypeAndSizeOnly() {
        let frame = FrameCodec.encode(.sendChannelText(channel: 1, timestamp: 1_234_567_890, text: "secret plans"))
        let line = Diagnostics.summary(frame, outgoing: true)
        #expect(line == "→ \(Command.sendChannelText(channel: 1, timestamp: 1_234_567_890, text: "").name) \(frame.count) B")
        #expect(!line.contains("secret"))
    }

    @Test func incomingFrameIsTypeAndSizeOnly() {
        // CHANNEL_MSG_RECV_V3 from the codec table, "Marco: hi!".
        let frame = hex("11 f2 00 00 00 03 00 00 b9 55 69 4d 61 72 63 6f 3a 20 68 69 21")
        let line = Diagnostics.summary(frame, outgoing: false)
        #expect(line == "← CHANNEL_MSG_RECV_V3 (0x11) 21 B")
        #expect(!line.contains("Marco"))
    }

    @Test func radioErrorShowsItsCode() {
        #expect(Diagnostics.summary(hex("01 02"), outgoing: false) == "← ERR (0x01) code=2 2 B")
    }

    @Test func unknownFramesShowTheirCode() {
        #expect(Diagnostics.summary(hex("7f 00"), outgoing: false) == "← frame 0x7f 2 B")
    }
}
