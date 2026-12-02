# Codec table: region codes

A region-scoped packet carries a 2-byte transport code computed from the region's key. Region key = first 16 bytes
of SHA-256 of `#<name>` (a name without `#` gets one: firmware TransportKeyStore.cpp:37-50, RegionMap.cpp:173-187).
Code = first 2 bytes, little-endian, of HMAC-SHA256(key, payload type byte + payload); 0000 becomes 0001 and FFFF
becomes FFFE (TransportKeyStore.cpp:4-18). Region names are the community's (MeshCore Italia: `it`, `it-laz`, …).

The runner computes key and code from `name`, `type` and `hex` (the payload) and compares them with `meaning`. The
expected values were produced by a separate Python encoder (standard `hashlib`/`hmac`), not by the app's code.

`meaning` vocabulary: `region  name=<name>  key=<hex>  type=<payload type>  code=0x<hex>`.

| case | direction | hex | meaning | source | confirmed |
|---|---|---|---|---|---|
| it-laz, payload type 5 | region code | 11 a1 b2 c3 d4 e5 f6 07 18 29 3a 4b 5c 6d 7e 8f 90 a1 b2 | region  name=it-laz  key=f27e119d42474f9ea3658a029cb93dc8  type=5  code=0xffde | TransportKeyStore.cpp:4-18, 37-50; RegionMap.cpp:173-187 | — |
| it, payload type 5 | region code | 11 a1 b2 c3 d4 e5 f6 07 18 29 3a 4b 5c 6d 7e 8f 90 a1 b2 | region  name=it  key=5db5bc4e9a91b4f819e356454adaac83  type=5  code=0xa907 | TransportKeyStore.cpp:4-18, 37-50; RegionMap.cpp:173-187 | — |
| it-laz, payload type 7 | region code | 5a 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 01 ab cd 02 02 02 02 02 02 02 02 02 02 02 02 02 02 02 02 | region  name=it-laz  key=f27e119d42474f9ea3658a029cb93dc8  type=7  code=0xc3f2 | TransportKeyStore.cpp:4-18, 37-50; RegionMap.cpp:173-187 | — |
