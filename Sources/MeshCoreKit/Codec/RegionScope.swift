import CryptoKit
import Foundation

/// Region (flood scope) keys and codes, as the firmware computes them (companion-v1.18.0):
/// key = first 16 bytes of SHA-256 of "#<name>" (TransportKeyStore.cpp:37-50; RegionMap.cpp:173-187);
/// code = first 2 bytes, little-endian, of HMAC-SHA256(key, payload type + payload), 0000 -> 0001, FFFF -> FFFE
/// (TransportKeyStore.cpp:4-18).
public enum RegionScope {
    /// Lowercase, without a leading "#" (MeshCore Italia writes codes this way: "it", "it-laz").
    public static func normalize(_ name: String) -> String {
        var n = name.trimmingCharacters(in: .whitespaces).lowercased()
        while n.hasPrefix("#") { n.removeFirst() }
        return n
    }

    public static func key(_ name: String) -> Data {
        Data(SHA256.hash(data: Data(("#" + normalize(name)).utf8))).prefix(16)
    }

    public static func code(key: Data, payloadType: UInt8, payload: Data) -> UInt16 {
        let mac = Array(HMAC<SHA256>.authenticationCode(for: Data([payloadType]) + payload, using: SymmetricKey(data: key)))
        let code = UInt16(mac[0]) | UInt16(mac[1]) << 8
        return code == 0 ? 1 : code == 0xFFFF ? 0xFFFE : code
    }

    /// MeshCore Italia's region codes (www.meshcoreitalia.it/regional-scope/): national and the 20 regions.
    public static let italianRegions = [
        "it", "it-abr", "it-bas", "it-cal", "it-cam", "it-emr", "it-fvg", "it-laz", "it-lig", "it-lom", "it-mar",
        "it-mol", "it-pie", "it-pug", "it-sar", "it-sic", "it-taa", "it-tos", "it-umb", "it-vda", "it-ven",
    ]
}
