# Codec table: reactions

A reaction is an ordinary text message, a convention shared by MeshCore One, MeshCore Open and PommeCore
(https://github.com/Avi0n/MeshCoreOne/blob/main/docs/Reactions.md). It names its target message by a code:
SHA-256 of the message's UTF-8 text followed by its sender timestamp (4 bytes, little-endian); the first 5 bytes,
in Crockford Base32 (alphabet `0123456789abcdefghjkmnpqrstvwxyz`, lowercase). For a channel message the text is the
body after `<name>: `. Wire text: in a channel `@[<sender of the target>]<emoji>\n<code>` (older apps:
`<emoji>@[<sender>]\n<code>`); in a direct message `<emoji>\n<code>`. `<emoji>` is a single emoji (one grapheme).

The expected values were produced by a separate Python encoder (standard `hashlib`, hand-written Base32), not by the
app's code; the first row is the example in MeshCore One's document.

- `reaction code` rows: `hex` is the hashed input (text bytes + timestamp); the runner checks that it is `text` +
  `timestamp` and computes the code.
- `channel text` / `direct text` rows: `hex` is a received message's text (UTF-8); the runner reads it as a reaction.

`meaning` vocabulary: `reaction code  text="<text>"  timestamp=<n>  code=<code>`;
`reaction  emoji=<emoji>  [to=<name>]  code=<code>`; `not a reaction`.

| case | direction | hex | meaning | source | confirmed |
|---|---|---|---|---|---|
| MeshCore One's own example | reaction code | 48 65 6c 6c 6f 80 00 92 65 | reaction code  text="Hello"  timestamp=1704067200  code=b45pc4ek | MeshCore One docs/Reactions.md | — |
| channel body | reaction code | 63 69 61 6f 00 b9 55 69 | reaction code  text="ciao"  timestamp=1767225600  code=j43vgphk | MeshCore One docs/Reactions.md | — |
| one minute later: different code | reaction code | 63 69 61 6f 3c b9 55 69 | reaction code  text="ciao"  timestamp=1767225660  code=xdwrserr | MeshCore One docs/Reactions.md | — |
| case matters | reaction code | 43 69 61 6f 00 b9 55 69 | reaction code  text="Ciao"  timestamp=1767225600  code=32v1q93d | MeshCore One docs/Reactions.md | — |
| my message | reaction code | 68 65 6c 6c 6f 00 b9 55 69 | reaction code  text="hello"  timestamp=1767225600  code=xdjh9p5b | MeshCore One docs/Reactions.md | — |
| question | reaction code | 63 69 20 73 65 69 3f 00 b9 55 69 | reaction code  text="ci sei?"  timestamp=1767225600  code=n0vnbqjp | MeshCore One docs/Reactions.md | — |
| non-ASCII text, UTF-8 bytes | reaction code | 63 61 66 66 c3 a8 20 e2 98 95 00 b9 55 69 | reaction code  text="caffè ☕"  timestamp=1767225600  code=1qe70d0w | MeshCore One docs/Reactions.md | — |
| channel reaction | channel text | 40 5b 4d 61 72 63 6f 5d f0 9f 91 8d 0a 6a 34 33 76 67 70 68 6b | reaction  emoji=👍  to=Marco  code=j43vgphk | MeshCore One docs/Reactions.md | — |
| channel reaction, older emoji-first order | channel text | f0 9f 91 8d 40 5b 4d 61 72 63 6f 5d 0a 6a 34 33 76 67 70 68 6b | reaction  emoji=👍  to=Marco  code=j43vgphk | MeshCore One docs/Reactions.md | — |
| upper-case code is read as lower case | channel text | 40 5b 4d 61 72 63 6f 5d f0 9f 91 8d 0a 4a 34 33 56 47 50 48 4b | reaction  emoji=👍  to=Marco  code=j43vgphk | MeshCore One docs/Reactions.md | — |
| emoji with a variation selector | channel text | 40 5b 4d 61 72 63 6f 5d e2 9d a4 ef b8 8f 0a 6a 34 33 76 67 70 68 6b | reaction  emoji=❤️  to=Marco  code=j43vgphk | MeshCore One docs/Reactions.md | — |
| direct reaction | direct text | f0 9f 91 8d 0a 78 64 6a 68 39 70 35 62 | reaction  emoji=👍  code=xdjh9p5b | MeshCore One docs/Reactions.md | — |
| text starting with an emoji | channel text | f0 9f 91 8d 20 61 6e 63 68 65 20 69 6f | not a reaction | MeshCore One docs/Reactions.md | — |
| words instead of one emoji | channel text | 40 5b 4d 61 72 63 6f 5d 20 63 69 61 6f 0a 6a 34 33 76 67 70 68 6b | not a reaction | MeshCore One docs/Reactions.md | — |
| code of 7 characters | channel text | 40 5b 4d 61 72 63 6f 5d f0 9f 91 8d 0a 6a 34 33 76 67 70 68 | not a reaction | MeshCore One docs/Reactions.md | — |
| u is not in the alphabet | channel text | 40 5b 4d 61 72 63 6f 5d f0 9f 91 8d 0a 6a 34 33 76 67 70 68 75 | not a reaction | MeshCore One docs/Reactions.md | — |
