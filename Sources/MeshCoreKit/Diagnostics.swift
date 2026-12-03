import Foundation
import os

/// Diagnostic log in Apple's unified logging (Console.app, `log show`): Bluetooth events, frame types and sizes,
/// timings and errors, so a dropped link or a silent radio can be explained afterwards.
/// Privacy (CLAUDE.md): never message text, names (not even the radio's Bluetooth name), keys, positions, paths or
/// payload bytes. Only values built here from frame codes, sizes, counts and error codes are marked public.
/// Read it with `scripts/logs.sh`.
public enum Diagnostics {
    public static let subsystem = "io.github.robydrupo.MeshMac"
    public static let bluetooth = Logger(subsystem: subsystem, category: "bluetooth")
    public static let frames = Logger(subsystem: subsystem, category: "frames")
    public static let app = Logger(subsystem: subsystem, category: "app")

    /// A frame as its type and size only, e.g. `→ SEND_CHANNEL_TXT_MSG (0x03) 42 B`. Never its bytes.
    public static func summary(_ frame: Data, outgoing: Bool) -> String {
        guard let code = frame.first else { return outgoing ? "→ empty frame" : "← empty frame" }
        let name: String
        if outgoing {
            name = (try? FrameCodec.decodeCommand(frame))?.name ?? String(format: "command 0x%02x", code)
        } else {
            name = radioFrameNames[code].map { "\($0) (\(String(format: "0x%02x", code)))" } ?? String(format: "frame 0x%02x", code)
        }
        let detail = !outgoing && code == 0x01 && frame.count >= 2 ? " code=\(frame[frame.startIndex + 1])" : ""
        return "\(outgoing ? "→" : "←") \(name)\(detail) \(frame.count) B"
    }

    /// `RESP_CODE_*` and `PUSH_CODE_*` (companion MyMesh.cpp:75-133).
    static let radioFrameNames: [UInt8: String] = [
        0x00: "OK", 0x01: "ERR", 0x02: "CONTACTS_START", 0x03: "CONTACT", 0x04: "END_OF_CONTACTS",
        0x05: "SELF_INFO", 0x06: "SENT", 0x07: "CONTACT_MSG_RECV", 0x08: "CHANNEL_MSG_RECV", 0x09: "CURR_TIME",
        0x0A: "NO_MORE_MESSAGES", 0x0B: "EXPORT_CONTACT", 0x0C: "BATT_AND_STORAGE", 0x0D: "DEVICE_INFO",
        0x0E: "PRIVATE_KEY", 0x0F: "DISABLED", 0x10: "CONTACT_MSG_RECV_V3", 0x11: "CHANNEL_MSG_RECV_V3",
        0x12: "CHANNEL_INFO", 0x13: "SIGN_START", 0x14: "SIGNATURE", 0x15: "CUSTOM_VARS", 0x16: "ADVERT_PATH",
        0x17: "TUNING_PARAMS", 0x18: "STATS", 0x19: "AUTOADD_CONFIG", 0x1B: "CHANNEL_DATA_RECV",
        0x1C: "DEFAULT_FLOOD_SCOPE", 0x1D: "CLI_REPLY",
        0x80: "ADVERT", 0x81: "PATH_UPDATED", 0x82: "SEND_CONFIRMED", 0x83: "MSG_WAITING", 0x84: "RAW_DATA",
        0x85: "LOGIN_SUCCESS", 0x86: "LOGIN_FAIL", 0x87: "STATUS_RESPONSE", 0x88: "LOG_RX_DATA", 0x89: "TRACE_DATA",
        0x8A: "NEW_ADVERT", 0x8B: "TELEMETRY_RESPONSE", 0x8C: "BINARY_RESPONSE", 0x8D: "PATH_DISCOVERY_RESPONSE",
        0x8E: "CONTROL_DATA", 0x8F: "CONTACT_DELETED", 0x90: "CONTACTS_FULL",
    ]

    /// An error as its domain, code and system description (CoreBluetooth texts name no device).
    public static func describe(_ error: Error?) -> String {
        guard let error else { return "no error given" }
        let ns = error as NSError
        return "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
    }
}
