import CommonCrypto
import CryptoKit
import Foundation

/// Group text encryption, as the firmware does it (companion-v1.18.0):
/// - plaintext: timestamp (u32 LE), flags 0 (plain), `"<sender>: <text>"` (BaseChatMesh.cpp:518-531);
/// - payload: channel hash, then encrypt-then-MAC (Mesh.cpp:540-558);
/// - cipher: AES-128-ECB with the key's first 16 bytes, last block zero-padded (Utils.cpp:85-106);
/// - MAC: HMAC-SHA256 keyed with the key zero-extended to 32 bytes, over the ciphertext, first 2 bytes (Utils.cpp:127-145);
/// - channel hash: first byte of SHA-256 of the key (BaseChatMesh.cpp:918).
/// Used to recognise copies of my own messages; never to read other people's.
public enum ChannelCrypto {
    /// The well-known Public channel key (spec "companion protocol"; firmware MyMesh.cpp:114).
    public static let publicKey = Data(base64Encoded: "izOH6cXN6mrJ5e26oRXNcg==")!

    /// A hashtag channel's key: the first 16 bytes of SHA-256 of its name, "#" included, so everyone typing the
    /// same name shares the channel (MeshCore One ChannelService.swift:162-170, JoinHashtagChannelView.swift:155).
    public static func hashtagSecret(_ name: String) -> Data {
        Data(SHA256.hash(data: Data(name.utf8)).prefix(16))
    }

    public static func channelHash(_ secret: Data) -> UInt8 {
        Array(SHA256.hash(data: secret))[0]
    }

    /// The `GRP_TXT` payload for this message.
    public static func encrypt(secret: Data, timestamp: UInt32, text: String) -> Data {
        var plain = Data()
        withUnsafeBytes(of: timestamp.littleEndian) { plain.append(contentsOf: $0) }
        plain.append(0)
        plain.append(Data(text.utf8))
        if plain.count % 16 != 0 { plain.append(Data(repeating: 0, count: 16 - plain.count % 16)) }
        let cipher = aes(secret.prefix(16), plain, operation: CCOperation(kCCEncrypt))
        return Data([channelHash(secret)]) + mac(secret, cipher) + cipher
    }

    /// Decrypts a `GRP_TXT` payload; nil if the channel hash or the MAC do not match.
    public static func decrypt(secret: Data, payload: Data) -> (timestamp: UInt32, text: String)? {
        let bytes = Array(payload)
        guard bytes.count >= 3 + 16, (bytes.count - 3) % 16 == 0, bytes[0] == channelHash(secret) else { return nil }
        let cipher = Data(bytes[3...])
        guard Data(bytes[1..<3]) == mac(secret, cipher) else { return nil }
        let plain = Array(aes(secret.prefix(16), cipher, operation: CCOperation(kCCDecrypt)))
        guard plain.count >= 5, plain[4] == 0 else { return nil }
        let timestamp = UInt32(plain[0]) | UInt32(plain[1]) << 8 | UInt32(plain[2]) << 16 | UInt32(plain[3]) << 24
        let text = plain[5...].prefix { $0 != 0 }
        return (timestamp, String(decoding: text, as: UTF8.self))
    }

    private static func mac(_ secret: Data, _ cipher: Data) -> Data {
        var key = secret.prefix(32)
        if key.count < 32 { key.append(Data(repeating: 0, count: 32 - key.count)) }
        let code = HMAC<SHA256>.authenticationCode(for: cipher, using: SymmetricKey(data: key))
        return Data(code).prefix(2)
    }

    private static func aes(_ key: Data, _ input: Data, operation: CCOperation) -> Data {
        var output = Data(count: input.count)
        var moved = 0
        let status = output.withUnsafeMutableBytes { out in
            input.withUnsafeBytes { inp in
                key.withUnsafeBytes { k in
                    CCCrypt(
                        operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                        k.baseAddress, key.count, nil, inp.baseAddress, input.count,
                        out.baseAddress, input.count, &moved)
                }
            }
        }
        precondition(status == kCCSuccess && moved == input.count, "AES failed: \(status)")
        return output
    }
}
