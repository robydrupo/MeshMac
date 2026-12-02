# Codec table: channel text encryption

The encrypted payload of a group text packet (`PAYLOAD_TYPE_GRP_TXT`), as it goes on air: channel hash (1 byte,
first byte of SHA-256 of the channel key), MAC (2 bytes), ciphertext. The plaintext is the timestamp (4 bytes,
little-endian), a flags byte (0, plain text) and `"<sender>: <text>"`. Layout: official spec "payloads" page
(group text) and the firmware source (companion-v1.18.0), cited per row. Cipher details are firmware only:
AES-128-ECB with the first 16 bytes of the key, last block zero-padded; MAC = HMAC-SHA256 keyed with the key
zero-extended to 32 bytes, over the ciphertext, first 2 bytes.

The runner encrypts `meaning` and compares the result with `hex`, then decrypts `hex` (checking the MAC) and
compares the result with `meaning`. The `hex` was produced by a separate Python encoder (standard `cryptography`
library), not by the app's code. The Public channel key is the well-known one (spec "companion protocol":
`izOH6cXN6mrJ5e26oRXNcg==`); the other key and all senders and texts are fictional.

`meaning` vocabulary: `channel_text  secret=<hex>  timestamp=<n>  "<sender>: <text>"`.

| case | direction | hex | meaning | source | confirmed |
|---|---|---|---|---|---|
| Public channel, one block + padding | channel text | 11 4f 54 61 ad d9 91 51 f5 86 49 52 4f b3 0a a2 ad 8f 89 b4 42 37 8d aa be a4 99 26 60 4e 17 7c 95 4c 72 | channel_text  secret=8b3387e9c5cdea6ac9e5edbaa115cd72  timestamp=1767225600  "MeshCore-Base: hello mesh" | BaseChatMesh.cpp:518-531; Mesh.cpp:540-558; Utils.cpp:85-145; spec payloads (group text) | — |
| Public channel, exactly two blocks (no padding) | channel text | 11 7d 99 61 ad d9 91 51 f5 86 49 52 4f b3 0a a2 ad 8f 89 fe 58 36 65 87 27 e6 0e a4 f6 26 9a e1 b6 0a 9b | channel_text  secret=8b3387e9c5cdea6ac9e5edbaa115cd72  timestamp=1767225600  "MeshCore-Base: twelve chars" | BaseChatMesh.cpp:518-531; Mesh.cpp:540-558; Utils.cpp:85-145; spec payloads (group text) | — |
| Fictional channel key | channel text | be 15 b5 94 0d 29 98 10 6b 31 35 b1 89 cb e2 79 98 17 87 | channel_text  secret=000102030405060708090a0b0c0d0e0f  timestamp=1767225660  "Marco: hi!" | BaseChatMesh.cpp:518-531; Mesh.cpp:540-558; Utils.cpp:85-145; spec payloads (group text) | — |
