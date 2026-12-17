import Foundation

/// A frame as readable text: the `meaning` vocabulary of `Specs/codec/frames.md`, also shown in the
/// app's frame log panel.
/// Fields are separated by two spaces; strings are quoted; binary values are lowercase hex.
public enum FrameMeaning {
    public static func describe(_ command: Command) -> String {
        switch command {
        case .appStart(let app):
            return "app_start  app=\(quoted(app))"
        case .deviceQuery(let version):
            return "device_query  app_version=\(version)"
        case .getContacts(let since):
            return since.map { "get_contacts  since=\($0)" } ?? "get_contacts"
        case .syncNextMessage:
            return "sync_next_message"
        case .sendText(let type, let attempt, let timestamp, let prefix, let text):
            return "send_text  to=\(hex(prefix))  type=\(name(type))  attempt=\(attempt)  timestamp=\(timestamp)  \(quoted(text))"
        case .sendChannelText(let channel, let timestamp, let text):
            return "send_channel  channel=\(channel)  timestamp=\(timestamp)  \(quoted(text))"
        case .sendSelfAdvert(let mode):
            return "send_advert  \(mode == .flood ? "flood" : "zero-hop")"
        case .getChannel(let index):
            return "get_channel  index=\(index)"
        case .setChannel(let index, let name, let secret):
            return "set_channel  index=\(index)  name=\(quoted(name))  secret=\(hex(secret))"
        case .addContact(let key, let type, let name):
            return "add_contact  key=\(hex(key))  type=\(Self.name(type))  name=\(quoted(name))  path=unknown"
        case .getDeviceTime:
            return "get_device_time"
        case .getTuningParams: return "get_tuning_params"
        case .setTxPower(let dBm): return "set_tx_power  dbm=\(dBm)"
        case .setTuningParams(let rx, let af): return "set_tuning_params  rx_delay=\(rx)  airtime_factor=\(af)"
        case .setOtherParams(let manual, let telemetry, let location, let multiAcks):
            return "set_other_params  manual_add=\(manual)  telemetry=\(String(format: "0x%02x", telemetry))  advert_loc_policy=\(location)  multi_acks=\(multiAcks)"
        case .setAutoAddConfig(let c, let hops):
            let bit = { (n: UInt8) in (c >> n) & 1 }
            return "set_autoadd_config  overwrite_oldest=\(bit(0))  companions=\(bit(1))  repeaters=\(bit(2))  rooms=\(bit(3))  sensors=\(bit(4))  max_hops=\(hops)"
        case .setPathHashMode(let mode): return "set_path_hash_mode  mode=\(mode)"
        case .setDefaultFloodScope(let name, let key):
            guard let name, let key else { return "set_default_flood_scope  none" }
            return "set_default_flood_scope  name=\(quoted(name))  key=\(hex(key))"
        case .setFloodScope(let key): return key.map { "set_flood_scope  key=\(hex($0))" } ?? "set_flood_scope  none"
        case .getAutoAddConfig: return "get_autoadd_config"
        case .getDefaultFloodScope: return "get_default_flood_scope"
        case .getBattAndStorage: return "get_batt_and_storage"
        case .sendTracePath(let tag, let auth, let flags, let path):
            return "send_trace  tag=\(hex32(tag))  auth=\(hex32(auth))  hash_size=\(1 << Int(flags & 0x03))  path=\(hex(path))"
        case .getStats(let type):
            return "get_stats  " + (type == 0 ? "core" : type == 1 ? "radio" : type == 2 ? "packets" : String(type))
        case .sendControlData(let payload):
            let bytes = Array(payload)
            if bytes.count >= 6, bytes[0] & 0xF0 == 0x80 {
                let tag = UInt32(bytes[2]) | UInt32(bytes[3]) << 8 | UInt32(bytes[4]) << 16 | UInt32(bytes[5]) << 24
                let filter = bytes[1] == Discovery.repeaterFilter ? "repeaters" : String(format: "0x%02x", bytes[1])
                return "send_control  discover  filter=\(filter)  tag=\(hex32(tag))"
                    + (bytes[0] & 1 == 1 ? "  prefix_only" : "") + (bytes.count >= 10 ? "  since=…" : "")
            }
            return "send_control  payload=\(hex(payload))"
        }
    }

    public static func describe(_ frame: RadioFrame) -> String {
        switch frame {
        case .response(let response):
            switch response {
            case .ok(let value):
                return value.map { "ok  value=\($0)" } ?? "ok"
            case .error(let code):
                return code.map { "error  code=\($0)" } ?? "error"
            case .contactsStart(let total):
                return "contacts_start  total=\(total)"
            case .contact(let c):
                return describe(contact: c, word: "contact")
            case .endOfContacts(let lastmod):
                return "end_of_contacts  lastmod=\(lastmod)"
            case .selfInfo(let s):
                return [
                    "self_info", "name=\(quoted(s.name))", "type=\(name(s.advertType))", "key=\(hex(s.publicKey))",
                    "tx_power=\(s.txPower)", "max_tx_power=\(s.maxTxPower)",
                    "lat=\(degrees(s.latitude))", "lon=\(degrees(s.longitude))",
                    "multi_acks=\(s.multiAcks)", "advert_loc_policy=\(s.advertLocationPolicy)",
                    String(format: "telemetry=0x%02x", s.telemetryModes), "manual_add=\(s.manualAddContacts)",
                    "freq_khz=\(s.frequencyKHz)", "bw_hz=\(s.bandwidthHz)",
                    "sf=\(s.spreadingFactor)", "cr=\(s.codingRate)",
                ].joined(separator: "  ")
            case .deviceInfo(let d):
                var parts = [
                    "device_info", "firmware=\(d.firmwareVersion)", "max_contacts=\(d.maxContacts)",
                    "max_channels=\(d.maxChannels)", "ble_pin=\(d.blePin)", "build=\(quoted(d.buildDate))",
                    "model=\(quoted(d.model))", "version=\(quoted(d.version))",
                ]
                if let r = d.clientRepeat { parts.append("repeat=\(r)") }
                if let m = d.pathHashMode { parts.append("path_hash_mode=\(m)") }
                return parts.joined(separator: "  ")
            case .sent(let flood, let ack, let timeout):
                return "sent  route=\(flood ? "flood" : "direct")  ack=\(hex32(ack))  timeout_ms=\(timeout)"
            case .contactMessage(let m):
                var parts = [m.snr == nil ? "contact_message" : "contact_message_v3", "from=\(hex(m.senderPrefix))"]
                if let snr = m.snr { parts.append("snr=\(snr)") }
                parts += ["path=\(path(m.pathLength, message: true))", "type=\(name(m.textType))", "timestamp=\(m.timestamp)"]
                if let extra = m.signedExtra { parts.append("extra=\(hex(extra))") }
                parts.append(quoted(m.text))
                return parts.joined(separator: "  ")
            case .channelMessage(let m):
                var parts = [m.snr == nil ? "channel_message" : "channel_message_v3", "channel=\(m.channel)"]
                if let snr = m.snr { parts.append("snr=\(snr)") }
                parts += ["path=\(path(m.pathLength, message: true))", "type=\(name(m.textType))", "timestamp=\(m.timestamp)", quoted(m.text)]
                return parts.joined(separator: "  ")
            case .noMoreMessages:
                return "no_more_messages"
            case .channelInfo(let index, let name, let secret):
                return "channel_info  index=\(index)  name=\(quoted(name))  secret=\(hex(secret))"
            case .currentTime(let time):
                return "curr_time  time=\(time)"
            case .tuningParams(let rx, let af):
                return "tuning_params  rx_delay=\(rx)  airtime_factor=\(af)"
            case .autoAddConfig(let c, let hops):
                let bit = { (n: UInt8) in (c >> n) & 1 }
                return "autoadd_config  overwrite_oldest=\(bit(0))  companions=\(bit(1))  repeaters=\(bit(2))  rooms=\(bit(3))  sensors=\(bit(4))  max_hops=\(hops)"
            case .defaultFloodScope(let name, _):
                return "default_flood_scope  " + (name.map { "name=\(quoted($0))" } ?? "none")
            case .battAndStorage(let mv, let used, let total):
                return "batt_and_storage  battery_mv=\(mv)  storage_used_kb=\(used)  storage_total_kb=\(total)"
            case .statsPackets(let p):
                return "stats_packets  recv=\(p.received)  sent=\(p.sent)  sent_flood=\(p.sentFlood)  sent_direct=\(p.sentDirect)  recv_flood=\(p.receivedFlood)  recv_direct=\(p.receivedDirect)  recv_errors=\(p.receiveErrors)"
            case .statsRadio(let noise, let rssi, let snr, let tx, let rx):
                return "stats_radio  noise_floor=\(noise)  last_rssi=\(rssi)  last_snr=\(snr)  tx_air_secs=\(tx)  rx_air_secs=\(rx)"
            }
        case .push(let push):
            switch push {
            case .advert(let key): return "advert  key=\(hex(key))"
            case .pathUpdated(let key): return "path_updated  key=\(hex(key))"
            case .contactDeleted(let key): return "contact_deleted  key=\(hex(key))"
            case .contactsFull: return "contacts_full"
            case .sendConfirmed(let ack, let trip): return "send_confirmed  ack=\(hex32(ack))  round_trip_ms=\(trip)"
            case .messageWaiting: return "message_waiting"
            case .rxLog(let snr, let rssi, let raw): return "rx_log  snr=\(snr)  rssi=\(rssi)  raw=\(hex(raw))"
            case .newAdvert(let c): return describe(contact: c, word: "new_advert")
            case .traceData(let t):
                return "trace_data  tag=\(hex32(t.tag))  auth=\(hex32(t.auth))  hash_size=\(t.hashSize)  path=\(hex(t.path))  snrs=\(t.snrs.map { "\($0)" }.joined(separator: ","))  final_snr=\(t.finalSNR)"
            case .controlData(let snr, let rssi, let path, let payload):
                var parts = ["control_data", "snr=\(snr)", "rssi=\(rssi)", "path=\(Self.path(path, message: false))"]
                if let a = Discovery.answer(payload) {
                    parts += ["discover_answer", "type=\(a.nodeType == 2 ? "repeater" : String(a.nodeType))", "heard_me=\(a.heardMe)",
                              "tag=\(hex32(a.tag))", "key=\(hex(a.publicKey))"]
                } else {
                    parts.append("payload=\(hex(payload))")
                }
                return parts.joined(separator: "  ")
            }
        }
    }

    /// A raw mesh packet (`on air`). Adverts show their payload fields; other types show the payload as hex.
    public static func describe(_ packet: MeshPacket) -> String {
        let route = switch packet.routeType {
        case .transportFlood: "transport_flood"
        case .flood: "flood"
        case .direct: "direct"
        case .transportDirect: "transport_direct"
        }
        var parts: [String] = []
        if packet.payloadType == MeshPacket.payloadTypeAdvert, let advert = try? FrameCodec.decodeAdvert(packet.payload) {
            parts = ["advert_packet", "route=\(route)", "version=\(packet.version)"]
            parts += pathParts(packet)
            parts += [
                "key=\(hex(advert.publicKey))", "timestamp=\(advert.timestamp)", "signature=\(hex(advert.signature))",
                "app_data=\(advert.appData.isEmpty ? "-" : hex(advert.appData))",
            ]
        } else {
            parts = ["packet", "route=\(route)", "type=\(packet.payloadType)", "version=\(packet.version)"]
            parts += pathParts(packet)
            parts.append("payload=\(packet.payload.isEmpty ? "-" : hex(packet.payload))")
        }
        return parts.joined(separator: "  ")
    }

    private static func pathParts(_ packet: MeshPacket) -> [String] {
        var parts: [String] = []
        if let codes = packet.transportCodes {
            parts.append("transport=" + codes.map { String(format: "0x%04x", $0) }.joined(separator: ","))
        }
        parts.append("path=\(path(packet.pathLength, message: false))")
        parts.append("path_bytes=\(packet.path.isEmpty ? "-" : hex(packet.path))")
        return parts
    }

    static func describe(contact c: ContactFrame, word: String) -> String {
        [
            word, "name=\(quoted(c.name))", "type=\(name(c.type))", "key=\(hex(c.publicKey))", "flags=\(c.flags)",
            "path=\(path(c.outPathLength, message: false))", "route=\(c.outPath.isEmpty ? "-" : hex(c.outPath))",
            "last_advert=\(c.lastAdvertTimestamp)", "lat=\(degrees(c.latitude))", "lon=\(degrees(c.longitude))",
            "lastmod=\(c.lastModified)",
        ].joined(separator: "  ")
    }

    /// `0xFF`: "unknown" for a contact's out path, "direct" for a received message.
    static func path(_ p: PathLength, message: Bool) -> String {
        if p.isUnknown { return message ? "direct" : "unknown" }
        return "\(p.hops) hop\(p.hops == 1 ? "" : "s"), \(p.hashSize)-byte hash"
    }

    static func name(_ type: AdvertType) -> String {
        switch type {
        case .none: "none"
        case .chat: "chat"
        case .repeater: "repeater"
        case .room: "room"
        case .sensor: "sensor"
        case .other(let raw): "\(raw)"
        }
    }

    static func name(_ type: TextType) -> String {
        switch type {
        case .plain: "plain"
        case .cliData: "cli_data"
        case .signedPlain: "signed"
        case .cliCommand: "cli_command"
        case .other(let raw): "\(raw)"
        }
    }

    static func hex(_ data: Data) -> String { data.hexString }
    static func hex32(_ v: UInt32) -> String { String(format: "0x%08x", v) }
    static func degrees(_ micro: Int32) -> String { String(format: "%.6f", Double(micro) / 1e6) }
    static func quoted(_ s: String) -> String { "\"\(s)\"" }
}
