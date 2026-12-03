/// How much text a message can carry (companion firmware 1.18).
public enum MessageLimits {
    /// MAX_TEXT_LEN = 10 × CIPHER_BLOCK_SIZE (BaseChatMesh.h:8). A longer direct message is refused
    /// (BaseChatMesh.cpp:453); channel text "<name>: <text>" is cut at this length (BaseChatMesh.cpp:523-527).
    public static let maxTextBytes = 160

    /// Bytes left for a message's text: in a channel the radio puts "<my name>: " in front of it.
    public static func room(for text: String, inChannel: Bool, nodeName: String) -> Int {
        maxTextBytes - (inChannel ? nodeName.utf8.count + 2 : 0) - text.utf8.count
    }
}
