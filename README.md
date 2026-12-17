# MeshMac

A native macOS client for [MeshCore](https://github.com/meshcore-dev/MeshCore) companion radios over Bluetooth LE,
written in Swift and SwiftUI.

> **Status: alpha.** Developed and tested against a Heltec V4 running MeshCore Companion **BLE** firmware v1.18
> (companion protocol 14). Other companion radios on the same firmware should work but have not been tested.
> Not affiliated with the MeshCore project.

**How to use it:** [`docs/user-guide.md`](docs/user-guide.md), a short task-by-task guide.

**No radio yet?** Build it (see [Build and run](#build-and-run)) and start it in demo mode: a small invented mesh,
no Bluetooth, nothing transmitted, nothing saved.

```sh
swift run MeshMac --demo
```

![Channel chat: who said what, through which repeater, and who passed your own message on](docs/screenshots/chat.png)

| | |
|---|---|
| ![A repeater: its position, a ping drawn hop by hop with each link's SNR, its route](docs/screenshots/repeater.png) | ![The Signal window: noise floor, repeaters you hear and that hear you, airtime](docs/screenshots/signal.png) |
| ![The mesh map: every node with a known position, coloured by how it was heard](docs/screenshots/map.png) | ![A direct message with its path, delivered](docs/screenshots/direct-message.png) |

<sub>Screenshots from demo mode: invented names, invented positions. `scripts/screenshots.sh` regenerates them.</sub>

## What it does

**Messaging**
- Public and private channels (every channel slot on the radio), direct messages listed by most recent, unread counts in the sidebar and
  Dock; a chat opens at the first message you haven't seen.
- **Add channels** the Mac way (⇧⌘N): join a hashtag channel, join a private one with its key, or create one.
- **meshcore:// links**: click one in a message (or open it from another app) to join a channel or add a contact, after a confirmation; share a channel as a link or a QR code.
- **Channel regions**: give a channel its own region; your messages there go out with it, everything else keeps the
  radio's default region (needs companion firmware 1.15).
- **Reactions** (compatible with other MeshCore apps) and a length counter so messages are never cut.
- Replies and `@[name]` mentions with autocomplete; messages that mention you are highlighted.
- Per-message details: time, hops, SNR and the repeater it came through; click to see **every copy heard**, grouped by the repeater heard directly, each **path on a map**.
- For messages you send: **"repeated by …"**, the repeaters that passed your message on, recognised by its encrypted
  bytes (nothing else is decrypted).
- Optional chat history (see Privacy).

**Your radio and the mesh around it**
- **Signal window:** noise floor (corrected for the Heltec V4's built-in amplifier), repeaters you hear directly and
  — with Discover — the ones that hear you, airtime against the EU 10% duty cycle, farthest nodes, activity.
  A **Live** mode refreshes every 3 seconds to find a better spot for the radio.
- **Packets:** every packet the radio hears, decoded (type, route, region scope, path, copies).
- **Node details** with a map, route, ID collisions; **ping** a repeater, the route a message came through or a
  route of repeaters you pick, drawn hop by hop with each link's SNR; **find the weak link** when a ping gets no
  answer.
- **Mesh map** of every node with a known position: icon by type, colour by how it was heard.
- **Adverts:** zero-hop or flood; for a flood advert, which repeaters passed it on.
- **Settings** (⌘,) with suggestions from the firmware, the EU rules and what your radio hears: transmit power,
  airtime limit, auto-add rules, location sharing, path hash size, default region (flood scope).

**Command-line tool** `meshcore-cli-swift` (read-only: it never transmits or changes settings):
`scan`, `info`, `check` (settings, keys, packets heard), `channels`, `verify` (decode every frame, write verdicts only).

## Compatibility

- **Radios:** any MeshCore radio running the **companion firmware, BLE variant**. All boards run the same companion
  code (about 90 board variants), and both chip families (ESP32, nRF52) expose the same Bluetooth service, so the
  board should not matter. Tested on a Heltec V4 with firmware 1.18.
- **Firmware versions:** MeshMac needs companion firmware **1.4 or later**. Features added later are hidden or
  explained on older radios: battery (1.7.1), airtime limit (1.7.3), discovery and live readings (1.10), path hash
  size (1.14), default region (1.15). Details: [`docs/architecture.md`](docs/architecture.md#4a-capabilities-firmware-versions).
- **Not supported:** the USB or Wi-Fi companion variants (same commands, different connection; possible future work),
  repeater and room-server firmware, Meshtastic.

## Requirements

- macOS 14 or later, Xcode 16 or later (Swift 6).
- A MeshCore companion radio with the **BLE** companion firmware.
- Only one Bluetooth client at a time: disconnect the phone app while MeshMac is connected.

## Build and run

```sh
git clone https://github.com/robydrupo/MeshMac.git
cd MeshMac
swift build
```

**From Xcode:** open `Package.swift`, choose the **MeshMac** scheme and **My Mac**, press **Run**.

**As an app in /Applications:**

```sh
scripts/make-app.sh --install
```

This builds a release version, bundles it with its icon and signs it with the App Sandbox, Bluetooth and outgoing
network (map tiles) entitlements. It signs with an *Apple Development* certificate if you have one (Xcode → Settings
→ Accounts), else with a self-signed certificate named **MeshMac Local Signing** if present
(Keychain Access → Certificate Assistant → Create a Certificate…, type *Code Signing*), else ad-hoc. A stable
identity avoids repeated Keychain prompts; an Apple Development certificate avoids them across rebuilds too.

**Demo mode:** add `--demo` (`swift run MeshMac --demo`, or `open -n /Applications/MeshMac.app --args --demo`). The
app runs on the same digital twin of the radio the tests use, with invented contacts, channels and messages. It
never opens Bluetooth, keeps everything in memory and does not change the radio it reconnects to normally.

**First connection:** click **Scan for radios**, then **Connect**. macOS asks for Bluetooth permission and, the
first time, for the radio's pairing PIN (default `123456`, or the one on the radio's screen).

## Tests

```sh
swift test
```

The project is built test-first around **executable specifications** ("Tests as Data",
[Martin Fowler / Matteo Vaccari](https://martinfowler.com/articles/tests-as-data.html)):

- `Specs/scenarios/*.scenario` — the app's behaviour as plain-text GIVEN / WHEN / THEN scenarios, run against a
  **digital twin** of the radio. Vocabulary: [`Specs/README.md`](Specs/README.md).
- `Specs/codec/*.md` — byte-level tables for every frame and packet the app reads or writes. Expected bytes are
  produced by encoders written separately from the app, from the firmware source; crypto rows use standard Python
  libraries.
- Unit tests for internal code live in separate targets.

In Xcode, the **Scenarios** scheme lists every scenario by name (run all, or one at a time); **Unit Tests** runs the
rest. Design: [`docs/architecture.md`](docs/architecture.md), [`docs/testing.md`](docs/testing.md).

**Trying it on a real radio:** `meshcore-cli-swift check --device <your radio's Bluetooth name>` shows its settings
and what it hears, without transmitting. Protocol details that are not on the official spec page come from the
firmware source and are cited (`file:line`) next to each layout.

## Privacy

- Nothing about other nodes (names, keys, positions, packets, paths) is written to disk; it stays in memory.
- **Chat history** is the one exception: direct messages, your own channel messages and the channels you mark
  "keep history", for 30 days, encrypted with a key kept in your Keychain, local only, deletable per chat or entirely.
- Map tiles come from Apple Maps, so Apple sees roughly which area you are looking at.

## On-air etiquette and regulations

MeshCore shares radio spectrum with everyone around you. MeshMac transmits only when you send a message, an advert,
a discovery or a ping — never on its own — and asks before anything that floods the mesh. Follow your local rules:
in the EU the 869.4–869.65 MHz band allows 500 mW e.r.p. with a **10% duty cycle** (CEPT ERC Recommendation 70-03,
band h1.7); the Signal window shows your airtime against it. Regional communities may use region scopes (e.g.
MeshCore Italia's `it`, `it-xxx` codes) and path hash conventions: the Settings window suggests them from the traffic
your radio hears.

## Contributing

Issues and pull requests are welcome. Behaviour changes start from a scenario: propose the `.scenario` change first,
then the code that makes it pass. Protocol layouts must cite the official spec or the firmware source.
[`CLAUDE.md`](CLAUDE.md) documents how the project is developed with Claude Code.

## License

[MIT](LICENSE). MeshCore firmware, whose source is cited throughout, is © its authors under the MIT licence.
