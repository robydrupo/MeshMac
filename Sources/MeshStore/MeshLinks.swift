import Foundation
import MeshCoreKit

/// A `meshcore://` link, as the MeshCore phone app's QR codes make them (firmware docs/qr_codes.md):
/// `meshcore://channel/add?name=…&secret=<32 hex>[&region_scope=…]` and
/// `meshcore://contact/add?name=…&public_key=<64 hex>&type=<1…4>`.
public enum MeshLink: Sendable, Equatable {
    case channel(name: String, secret: Data?, region: String?)
    case contact(name: String, publicKey: Data, type: ContactType)

    public static let scheme = "meshcore"

    /// Parses a link; throws why a `meshcore://` link is not usable. Nil when it is not a `meshcore://` link.
    public static func parse(_ text: String) throws -> MeshLink? {
        guard let components = URLComponents(string: text), components.scheme?.lowercased() == scheme else { return nil }
        // Form encoding: "+" is a space (the official example: name=Example+Contact).
        var query: [String: String] = [:]
        for item in components.percentEncodedQueryItems ?? [] {
            let value = (item.value ?? "").replacingOccurrences(of: "+", with: "%20")
            query[item.name] = value.removingPercentEncoding ?? value
        }
        switch (components.host?.lowercased(), components.path) {
        case ("channel", "/add"):
            let name = (query["name"] ?? "").trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { throw LinkError("not a valid channel link: it has no name") }
            let region = query["region_scope"].map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
            if let hex = query["secret"], !hex.isEmpty {
                guard let secret = Self.hex(hex, bytes: 16) else {
                    throw LinkError("not a valid channel link: the key must be 32 hexadecimal characters")
                }
                return .channel(name: name, secret: secret, region: region)
            }
            guard name.hasPrefix("#"), name.count > 1 else { throw LinkError("not a valid channel link: a private channel needs its key") }
            return .channel(name: name, secret: nil, region: region)
        case ("contact", "/add"):
            let name = (query["name"] ?? "").trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { throw LinkError("not a valid contact link: it has no name") }
            guard let key = query["public_key"].flatMap({ Self.hex($0, bytes: 32) }) else {
                throw LinkError("not a valid contact link: the key must be 64 hexadecimal characters")
            }
            let type: ContactType? = switch query["type"] {
            case "1": .companion
            case "2": .repeater
            case "3": .room
            case "4": .sensor
            default: nil
            }
            guard let type else { throw LinkError("not a valid contact link: unknown contact type") }
            return .contact(name: name, publicKey: key, type: type)
        default:
            throw LinkError("MeshMac does not know this kind of link")
        }
    }

    /// The link that shares a channel (the MeshCore phone app reads it too).
    public static func channelLink(name: String, secret: Data) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~ ")
        let encoded = (name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name).replacingOccurrences(of: " ", with: "+")
        return "meshcore://channel/add?name=\(encoded)&secret=\(secret.map { String(format: "%02x", $0) }.joined())"
    }

    static func hex(_ text: String, bytes: Int) -> Data? {
        let chars = Array(text)
        guard chars.count == bytes * 2, chars.allSatisfy(\.isHexDigit) else { return nil }
        return Data(stride(from: 0, to: chars.count, by: 2).map { UInt8(String(chars[$0...$0 + 1]), radix: 16)! })
    }
}

public struct LinkError: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String
    init(_ description: String) { self.description = description }
}

/// What an opened link would add, shown for the user to accept. Nothing is written before they do.
public struct LinkOffer: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case joinChannel(name: String, secret: Data)
        case addContact(name: String, publicKey: Data, type: ContactType)
    }
    /// Nil when the link cannot be used (`problem` says why).
    public var action: Action?
    public var warnings: [String] = []
    public var problem: String?
}
