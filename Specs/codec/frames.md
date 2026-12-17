# Codec table: BLE frame ↔ meaning

Each row is a stateless test case: the runner decodes `hex` and compares the result with `meaning`
field by field, then re-encodes the decoded frame (both directions) and compares it with `hex`.

Rows use **fictional data** (see `../README.md`, "Oracle"). Each layout comes from the official spec
(https://docs.meshcore.io/companion_protocol/) or the firmware source of the radio's version (companion-v1.18.0;
`MyMesh.cpp` = `examples/companion_radio/MyMesh.cpp`), cited in `source`. Rows marked "spec … example" use the
spec page's own bytes unchanged. The `hex` of the other rows was produced by an encoder written separately from
the app's codec, straight from the firmware layout.
`confirmed` names the verification log (`Specs/captures/`) where a real frame of that type decoded correctly,
or `—` if not yet confirmed on the radio.

`meaning` vocabulary: the frame name, then fields separated by two spaces. Strings are quoted, binary values
are lowercase hex, `ack` values are hex `0x…`, latitude/longitude are degrees with 6 decimals.
`path`: `unknown` (no known path), `direct` (message arrived direct) or `<n> hops, <s>-byte hash`.

| case | direction | hex | meaning | source | confirmed |
|---|---|---|---|---|---|
| APP_START, spec example | app→radio | 01 00 00 00 00 00 00 00 6d 63 63 6c 69 | app_start  app="mccli" | spec: APP_START example | 2026-12-01-verify.log |
| DEVICE_QUERY, spec example | app→radio | 16 03 | device_query  app_version=3 | spec: DEVICE_QUERY example | 2026-12-01-verify.log |
| SEND_CHANNEL_TXT_MSG, spec example | app→radio | 03 00 01 d2 02 96 49 48 65 6c 6c 6f | send_channel  channel=1  timestamp=1234567890  "Hello" | spec: SEND_CHANNEL_MESSAGE example | — |
| GET_CONTACTS | app→radio | 04 | get_contacts | MyMesh.cpp:1238 | 2026-12-01-verify.log |
| SYNC_NEXT_MESSAGE | app→radio | 0a | sync_next_message | spec: GET_MESSAGE; MyMesh.cpp:1415 | — |
| SEND_TXT_MSG to Giulia | app→radio | 02 00 00 00 b9 55 69 6a 00 02 01 02 03 68 65 6c 6c 6f 20 66 72 6f 6d 20 74 68 65 20 6d 65 73 68 | send_text  to=6a0002010203  type=plain  attempt=0  timestamp=1767225600  "hello from the mesh" | MyMesh.cpp:1132 | — |
| SEND_SELF_ADVERT zero-hop | app→radio | 07 00 | send_advert  zero-hop | MyMesh.cpp:1297 | — |
| SEND_SELF_ADVERT flood | app→radio | 07 01 | send_advert  flood | MyMesh.cpp:1297 | — |
| GET_CHANNEL, spec example | app→radio | 1f 01 | get_channel  index=1 | spec: GET_CHANNEL example; MyMesh.cpp:1752 | — |
| SET_CHANNEL, hashtag channel | app→radio | 20 01 23 63 69 63 6c 69 73 6d 6f 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 e8 65 10 33 ec 84 31 d8 34 5c f9 20 df 03 e1 66 | set_channel  index=1  name="#ciclismo"  secret=e8651033ec8431d8345cf920df03e166 | MyMesh.cpp:1769-1780 (key: first 16 bytes of SHA-256 of "#ciclismo") | — |
| SET_CHANNEL, clearing a slot | app→radio | 20 02 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 | set_channel  index=2  name=""  secret=00000000000000000000000000000000 | MyMesh.cpp:1769-1780 | — |
| ADD_UPDATE_CONTACT, a repeater from a link | app→radio | 09 5e 1e c7 ed 5e 1e c7 ed 5e 1e c7 ed 5e 1e c7 ed 5e 1e c7 ed 5e 1e c7 ed 5e 1e c7 ed 5e 1e c7 ed 02 00 ff 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 52 6f 63 63 61 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 | add_contact  key=5e1ec7ed5e1ec7ed5e1ec7ed5e1ec7ed5e1ec7ed5e1ec7ed5e1ec7ed5e1ec7ed  type=repeater  name="Rocca"  path=unknown | MyMesh.cpp:196-217, 1328-1348 (path unknown = 0xff, ContactInfo.h:6; last advert 0; lat/lon 0, sent so a new contact's position is not left unset) | — |
| GET_DEVICE_TIME | app→radio | 05 | get_device_time | MyMesh.cpp:1281 | — |
| SEND_CONTROL_DATA, discover repeaters | app→radio | 37 80 04 78 56 34 12 | send_control  discover  filter=repeaters  tag=0x12345678 | companion MyMesh.cpp:2015-2021; simple_repeater MyMesh.cpp:786-803 | — |
| GET_STATS radio | app→radio | 38 01 | get_stats  radio | MyMesh.cpp:1914-1915 (not on the spec page) | — |
| GET_STATS packets | app→radio | 38 02 | get_stats  packets | MyMesh.cpp:1914, 1943 (not on the spec page) | — |
| SEND_TRACE_PATH, ping one repeater | app→radio | 24 78 56 34 12 00 00 00 00 00 5a | send_trace  tag=0x12345678  auth=0x00000000  hash_size=1  path=5a | MyMesh.cpp:1813-1838 (not on the spec page) | — |
| GET_TUNING_PARAMS | app→radio | 2b | get_tuning_params | MyMesh.cpp:1481 (not on the spec page) | — |
| GET_AUTOADD_CONFIG | app→radio | 3b | get_autoadd_config | MyMesh.cpp:2030 (not on the spec page) | — |
| GET_DEFAULT_FLOOD_SCOPE | app→radio | 40 | get_default_flood_scope | MyMesh.cpp:2006 (not on the spec page) | — |
| GET_BATT_AND_STORAGE | app→radio | 14 | get_batt_and_storage | MyMesh.cpp:1517 (not on the spec page) | — |
| SET_RADIO_TX_POWER | app→radio | 0c 14 | set_tx_power  dbm=20 | MyMesh.cpp:1460-1469 (not on the spec page) | — |
| SET_TUNING_PARAMS | app→radio | 15 00 00 00 00 28 23 00 00 | set_tuning_params  rx_delay=0.0  airtime_factor=9.0 | MyMesh.cpp:1470-1480 (not on the spec page) | — |
| SET_OTHER_PARAMS | app→radio | 26 01 00 00 00 | set_other_params  manual_add=1  telemetry=0x00  advert_loc_policy=0  multi_acks=0 | MyMesh.cpp:1488-1502 (not on the spec page) | — |
| SET_AUTOADD_CONFIG | app→radio | 3a 06 03 | set_autoadd_config  overwrite_oldest=0  companions=1  repeaters=1  rooms=0  sensors=0  max_hops=3 | MyMesh.cpp:2023-2029 (not on the spec page) | — |
| SET_PATH_HASH_MODE | app→radio | 3d 00 01 | set_path_hash_mode  mode=1 | MyMesh.cpp:1503-1510 (not on the spec page) | — |
| SET_DEFAULT_FLOOD_SCOPE it-laz | app→radio | 3f 69 74 2d 6c 61 7a 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 f2 7e 11 9d 42 47 4f 9e a3 65 8a 02 9c b9 3d c8 | set_default_flood_scope  name="it-laz"  key=f27e119d42474f9ea3658a029cb93dc8 | MyMesh.cpp:1989-2005 (not on the spec page) | — |
| SET_DEFAULT_FLOOD_SCOPE clear | app→radio | 3f | set_default_flood_scope  none | MyMesh.cpp:1989-2005 (not on the spec page) | — |
| SET_FLOOD_SCOPE_KEY rocca | app→radio | 36 00 b7 66 06 8d 22 a6 ee 06 7a eb 38 35 b0 09 76 32 | set_flood_scope  key=b766068d22a6ee067aeb3835b0097632 | MyMesh.cpp:1978-1985 (v1.18; same layout since companion 1.15, MyMesh.cpp:1886-1892 there; not on the spec page). Key = SHA-256("#rocca") first 16 bytes | — |
| SET_FLOOD_SCOPE_KEY clear | app→radio | 36 00 | set_flood_scope  none | MyMesh.cpp:1978-1985 (no key = reset the override) | — |
| OK | radio→app | 00 | ok | MyMesh.cpp:153 | — |
| ERROR not found | radio→app | 01 02 | error  code=2 | MyMesh.cpp:158; spec: error codes | — |
| SELF_INFO | radio→app | 05 01 0a 16 a1 b2 c3 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 00 00 00 00 00 00 00 00 00 00 00 00 77 44 0d 00 24 f4 00 00 08 08 4d 65 73 68 43 6f 72 65 2d 42 61 73 65 | self_info  name="MeshCore-Base"  type=chat  key=a1b2c30102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d  tx_power=10  max_tx_power=22  lat=0.000000  lon=0.000000  multi_acks=0  advert_loc_policy=0  telemetry=0x00  manual_add=0  freq_khz=869495  bw_hz=62500  sf=8  cr=8 | spec: SELF_INFO; MyMesh.cpp:1084 | 2026-12-01-verify.log |
| DEVICE_INFO | radio→app | 0d 0e af 28 40 e2 01 00 31 35 2d 4f 63 74 2d 32 30 32 36 00 48 65 6c 74 65 63 20 56 34 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 76 31 2e 31 38 2e 30 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01 | device_info  firmware=14  max_contacts=350  max_channels=40  ble_pin=123456  build="15-Oct-2026"  model="Heltec V4"  version="v1.18.0"  repeat=0  path_hash_mode=1 | spec: DEVICE_INFO; MyMesh.cpp:1056 | 2026-12-01-verify.log |
| CONTACTS_START | radio→app | 02 02 00 00 00 | contacts_start  total=2 | MyMesh.cpp:1247 | 2026-12-01-verify.log |
| CONTACT Rocca, direct neighbour | radio→app | 03 5a 00 01 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 02 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 52 6f 63 63 61 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 b9 55 69 a0 37 a0 00 00 2d 31 01 01 b9 55 69 | contact  name="Rocca"  type=repeater  key=5a00010102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d  flags=0  path=0 hops, 1-byte hash  route=-  last_advert=1767225600  lat=10.500000  lon=20.000000  lastmod=1767225601 | MyMesh.cpp:171 (writeContactRespFrame) | 2026-12-01-verify.log |
| CONTACT Giulia, 2 hops | radio→app | 03 6a 00 02 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 01 00 02 aa bb 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 47 69 75 6c 69 61 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 b9 55 69 00 00 00 00 00 00 00 00 01 b9 55 69 | contact  name="Giulia"  type=chat  key=6a00020102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d  flags=0  path=2 hops, 1-byte hash  route=aabb  last_advert=1767225600  lat=0.000000  lon=0.000000  lastmod=1767225601 | MyMesh.cpp:171 (writeContactRespFrame) | 2026-12-01-verify.log |
| END_OF_CONTACTS | radio→app | 04 01 b9 55 69 | end_of_contacts  lastmod=1767225601 | MyMesh.cpp:2404 | 2026-12-01-verify.log |
| SENT | radio→app | 06 01 78 56 34 12 e0 2e 00 00 | sent  route=flood  ack=0x12345678  timeout_ms=12000 | spec: MSG_SENT; MyMesh.cpp:1165 | — |
| CONTACT_MSG_RECV_V3 from Giulia | radio→app | 10 19 00 00 6a 00 02 01 02 03 ff 00 00 b9 55 69 61 72 65 20 79 6f 75 20 74 68 65 72 65 3f | contact_message_v3  from=6a0002010203  snr=6.25  path=direct  type=plain  timestamp=1767225600  "are you there?" | spec: CONTACT_MSG_RECV_V3; MyMesh.cpp:440 | — |
| CHANNEL_MSG_RECV_V3 from Marco | radio→app | 11 f2 00 00 00 03 00 00 b9 55 69 4d 61 72 63 6f 3a 20 68 69 21 | channel_message_v3  channel=0  snr=-3.5  path=3 hops, 1-byte hash  type=plain  timestamp=1767225600  "Marco: hi!" | spec: CHANNEL_MSG_RECV_V3; MyMesh.cpp:558; BaseChatMesh.cpp:523 | — |
| CURR_TIME | radio→app | 09 00 b9 55 69 | curr_time  time=1767225600 | spec: PACKET_CURRENT_TIME; MyMesh.cpp:1283-1286 | — |
| NO_MORE_MESSAGES | radio→app | 0a | no_more_messages | spec: NO_MORE_MSGS; MyMesh.cpp:1421 | — |
| CHANNEL_INFO Public | radio→app | 12 00 50 75 62 6c 69 63 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 | channel_info  index=0  name="Public"  secret=0102030405060708090a0b0c0d0e0f10 | spec: CHANNEL_INFO; MyMesh.cpp:1756 | — |
| ADVERT push, known contact | radio→app | 80 5a 00 01 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d | advert  key=5a00010102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d | MyMesh.cpp:363 | — |
| PATH_UPDATED push | radio→app | 81 6a 00 02 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d | path_updated  key=6a00020102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d | MyMesh.cpp:409 | — |
| SEND_CONFIRMED push | radio→app | 82 78 56 34 12 29 09 00 00 | send_confirmed  ack=0x12345678  round_trip_ms=2345 | MyMesh.cpp:426 (spec page shows a 6-byte ack; firmware sends 4+4) | — |
| CONTACT_DELETED push | radio→app | 8f 6b 00 04 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d | contact_deleted  key=6b00040102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d | MyMesh.cpp:343-350 (onContactOverwrite) | — |
| CONTACTS_FULL push | radio→app | 90 | contacts_full | MyMesh.cpp:352-357 (onContactsFull) | — |
| MSG_WAITING push | radio→app | 83 | message_waiting | spec: PACKET_MESSAGES_WAITING; MyMesh.cpp:471 | — |
| LOG_RX_DATA push | radio→app | 88 1e a4 11 22 33 | rx_log  snr=7.5  rssi=-92  raw=112233 | MyMesh.cpp:291 (logRxRaw) | — |
| NEW_ADVERT push, Colle | radio→app | 8a 7a 00 03 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 02 00 ff 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 43 6f 6c 6c 65 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 b9 55 69 40 be a1 00 a0 b3 32 01 01 b9 55 69 | new_advert  name="Colle"  type=repeater  key=7a00030102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d  flags=0  path=unknown  route=-  last_advert=1767225600  lat=10.600000  lon=20.100000  lastmod=1767225601 | MyMesh.cpp:361 | — |
| CONTROL_DATA push, discover answer | radio→app | 8e 12 a1 00 92 08 78 56 34 12 5a 00 01 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d | control_data  snr=4.5  rssi=-95  path=0 hops, 1-byte hash  discover_answer  type=repeater  heard_me=2.0  tag=0x12345678  key=5a00010102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d | companion MyMesh.cpp:810-827; simple_repeater MyMesh.cpp:808-812 | — |
| STATS radio | radio→app | 18 01 8a ff a1 12 88 00 00 00 50 05 00 00 | stats_radio  noise_floor=-118  last_rssi=-95  last_snr=4.5  tx_air_secs=136  rx_air_secs=1360 | MyMesh.cpp:1929-1943 (not on the spec page) | — |
| STATS packets | radio→app | 18 02 78 00 00 00 08 00 00 00 06 00 00 00 02 00 00 00 64 00 00 00 14 00 00 00 03 00 00 00 | stats_packets  recv=120  sent=8  sent_flood=6  sent_direct=2  recv_flood=100  recv_direct=20  recv_errors=3 | MyMesh.cpp:1943-1961 (not on the spec page) | — |
| SENT, reply to a trace | radio→app | 06 00 78 56 34 12 88 13 00 00 | sent  route=direct  ack=0x12345678  timeout_ms=5000 | MyMesh.cpp:1829-1834 | — |
| TRACE_DATA push, one hop | radio→app | 89 00 01 00 78 56 34 12 00 00 00 00 5a e6 e0 | trace_data  tag=0x12345678  auth=0x00000000  hash_size=1  path=5a  snrs=-6.5  final_snr=-8.0 | MyMesh.cpp:855-879 (not on the spec page) | — |
| TUNING_PARAMS | radio→app | 17 00 00 00 00 28 23 00 00 | tuning_params  rx_delay=0.0  airtime_factor=9.0 | MyMesh.cpp:1481-1487 (not on the spec page) | — |
| AUTOADD_CONFIG | radio→app | 19 04 02 | autoadd_config  overwrite_oldest=0  companions=0  repeaters=1  rooms=0  sensors=0  max_hops=2 | MyMesh.cpp:2030-2035; 147-151 (not on the spec page) | — |
| DEFAULT_FLOOD_SCOPE, none set | radio→app | 1c | default_flood_scope  none | MyMesh.cpp:2006-2014 (not on the spec page) | — |
| BATT_AND_STORAGE | radio→app | 0c 04 10 78 00 00 00 00 04 00 00 | batt_and_storage  battery_mv=4100  storage_used_kb=120  storage_total_kb=1024 | MyMesh.cpp:1517-1527 (not on the spec page) | — |
| DEFAULT_FLOOD_SCOPE it-laz | radio→app | 1c 69 74 2d 6c 61 7a 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 f2 7e 11 9d 42 47 4f 9e a3 65 8a 02 9c b9 3d c8 | default_flood_scope  name="it-laz" | MyMesh.cpp:2006-2014 (not on the spec page) | — |
