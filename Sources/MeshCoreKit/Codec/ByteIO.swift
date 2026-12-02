import Foundation

/// Why a frame could not be decoded.
public enum FrameDecodingError: Error, Sendable, Equatable, CustomStringConvertible {
    case empty
    case unknownCode(UInt8)
    case tooShort(expected: Int, actual: Int)
    case unexpectedLength(allowed: [Int], actual: Int)
    case invalidValue(String)

    public var description: String {
        switch self {
        case .empty: "empty frame"
        case .unknownCode(let code): String(format: "unknown code 0x%02x", code)
        case .tooShort(let expected, let actual): "too short: \(actual) bytes, need at least \(expected)"
        case .unexpectedLength(let allowed, let actual):
            "unexpected length \(actual) (allowed: \(allowed.map(String.init).joined(separator: ", ")))"
        case .invalidValue(let what): "invalid value: \(what)"
        }
    }
}

/// Little-endian reader (spec: "multi-byte integers are little-endian").
struct ByteReader {
    private let bytes: [UInt8]
    private(set) var offset = 0

    init(_ data: Data) { bytes = Array(data) }

    var count: Int { bytes.count }
    var remaining: Int { bytes.count - offset }

    private mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
        guard remaining >= n else { throw FrameDecodingError.tooShort(expected: offset + n, actual: bytes.count) }
        defer { offset += n }
        return bytes[offset..<offset + n]
    }

    mutating func u8() throws -> UInt8 { try take(1).first! }
    mutating func i8() throws -> Int8 { Int8(bitPattern: try u8()) }

    mutating func u32() throws -> UInt32 {
        try take(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }
    mutating func u16() throws -> UInt16 {
        let b = try take(2)
        return UInt16(b[b.startIndex]) | UInt16(b[b.startIndex + 1]) << 8
    }
    mutating func i16() throws -> Int16 {
        let b = try take(2)
        return Int16(bitPattern: UInt16(b[b.startIndex]) | UInt16(b[b.startIndex + 1]) << 8)
    }

    mutating func data(_ n: Int) throws -> Data { Data(try take(n)) }

    mutating func rest() -> Data {
        defer { offset = bytes.count }
        return Data(bytes[offset...])
    }

    /// Fixed-size, NUL-padded UTF-8 field. Invalid UTF-8 is replaced (the firmware truncates by bytes).
    mutating func fixedString(_ n: Int) throws -> String {
        let field = try take(n)
        return String(decoding: field.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// UTF-8 text up to the end of the frame.
    mutating func restString() -> String {
        String(decoding: rest(), as: UTF8.self)
    }
}

/// Little-endian writer, the mirror of `ByteReader`.
struct ByteWriter {
    private(set) var data = Data()

    mutating func u8(_ v: UInt8) { data.append(v) }
    mutating func i8(_ v: Int8) { data.append(UInt8(bitPattern: v)) }
    mutating func u32(_ v: UInt32) { for i in 0..<4 { data.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
    mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
    mutating func u16(_ v: UInt16) { data.append(UInt8(v & 0xFF)); data.append(UInt8(v >> 8)) }
    mutating func i16(_ v: Int16) { let u = UInt16(bitPattern: v); data.append(UInt8(u & 0xFF)); data.append(UInt8(u >> 8)) }
    mutating func bytes(_ d: Data) { data.append(d) }

    /// Fixed-size field: at most `n - 1` bytes of UTF-8, then NUL padding (like the firmware's `strzcpy`).
    mutating func fixedString(_ s: String, _ n: Int) {
        let utf8 = Array(s.utf8.prefix(n - 1))
        data.append(contentsOf: utf8)
        data.append(contentsOf: [UInt8](repeating: 0, count: n - utf8.count))
    }

    /// Fixed-size binary field, zero padded.
    mutating func padded(_ d: Data, _ n: Int) {
        let prefix = d.prefix(n)
        data.append(prefix)
        data.append(contentsOf: [UInt8](repeating: 0, count: n - prefix.count))
    }

    mutating func string(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
}
