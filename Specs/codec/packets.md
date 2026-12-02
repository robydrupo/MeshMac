# Codec table: raw mesh packets (on air)

Packets as received over the air, e.g. inside a `LOG_RX_DATA` push (see `frames.md`). Same rules as `frames.md`:
fictional data, layouts from the firmware source of the radio's version (companion-v1.18.0), `hex` built by an encoder
written separately from the app's codec. The runner decodes `hex`, compares with `meaning` field by field, then
re-encodes and compares with `hex`.

`meaning` vocabulary: `advert_packet` for adverts (payload type 4), otherwise `packet` with the payload as hex.
`route`: `flood`, `direct`, `transport_flood`, `transport_direct`. `path` as in `frames.md`; `path_bytes` and
`app_data` are hex, `-` when empty.

| case | direction | hex | meaning | source | confirmed |
|---|---|---|---|---|---|
| Zero-hop advert from Rocca | on air | 12 00 5a 00 01 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 01 b9 55 69 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e | advert_packet  route=direct  version=0  path=0 hops, 1-byte hash  path_bytes=-  key=5a00010102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d  timestamp=1767225601  signature=5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e  app_data=- | Mesh.cpp:404 (createAdvert), Mesh.cpp:717 (sendZeroHop) | — |
| Flood advert from Colle, 2 hops | on air | 11 02 aa bb 7a 00 03 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 01 b9 55 69 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 5e 81 | advert_packet  route=flood  version=0  path=2 hops, 1-byte hash  path_bytes=aabb  key=7a00030102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d  timestamp=1767225601  signature=5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e  app_data=81 | Dispatcher.cpp:150; Mesh.cpp:404 | — |
| Transport flood group text, 1 hop, 2-byte hash | on air | 14 34 12 cd ab 41 01 02 ab cd | packet  route=transport_flood  type=5  version=0  transport=0x1234,0xabcd  path=1 hop, 2-byte hash  path_bytes=0102  payload=abcd | Dispatcher.cpp:150; Packet.h:8-32 | — |
