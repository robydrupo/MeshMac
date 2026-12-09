import Foundation

extension Sequence where Element == UInt8 {
    /// Lowercase hex, two digits per byte, no separator (`a1b2c3`).
    public var hexString: String { map { String(format: "%02x", $0) }.joined() }
}

extension Data {
    /// Bytes from hex digits (two per byte, either case); nil if the text is not whole bytes of hex.
    public init?(hex: String) {
        let chars = Array(hex)
        guard chars.count.isMultiple(of: 2), chars.allSatisfy(\.isHexDigit) else { return nil }
        self.init(stride(from: 0, to: chars.count, by: 2).map { UInt8(String(chars[$0...$0 + 1]), radix: 16)! })
    }
}
