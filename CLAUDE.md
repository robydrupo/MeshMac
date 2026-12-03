# MeshMac — macOS client for MeshCore

Native macOS app (Swift + SwiftUI) that connects to a **Heltec WiFi LoRa 32 V4** radio running **MeshCore Companion firmware (BLE variant)** over Bluetooth LE. Development is done with the Mac connected to the radio over Bluetooth.

## Protocol source of truth
- Official spec: https://docs.meshcore.io/companion_protocol/
- Firmware/sources: https://github.com/meshcore-dev/MeshCore (`examples/companion_radio`)
- **Never invent command codes or byte layouts.** If a detail is unclear, read the spec or the source; if still in doubt, ask me.

## Transport: Bluetooth LE (Nordic UART Service)
- Service `6E400001-B5A3-F393-E0A9-E50E24DCCA9E`
- RX (app writes) `6E400002-B5A3-F393-E0A9-E50E24DCCA9E`
- TX (radio notifies) `6E400003-B5A3-F393-E0A9-E50E24DCCA9E`
- One frame = one characteristic value, no extra header.
- The radio runs the **BLE** variant of the companion firmware. The app supports BLE only.

## BLE / development notes
- Pairing PIN: 123456 by default, or the one shown on the V4's OLED.
- The radio accepts only one BLE client at a time: the phone app must be disconnected during development.
- Handle automatic reconnection, disconnections mid-send, and Bluetooth off/unauthorized states.
- Respect the maximum frame size given in the spec; one frame = one write to the RX characteristic.
- The CLI will ask macOS for Bluetooth permission for Terminal (or the IDE) on first run.

## Architecture
```
Transport (protocol)     -> BLETransport, MockTransport (to develop UI and tests without the radio)
FrameCodec               -> encode/decode of command/response payloads
MeshCoreClient           -> commands, responses, pushes; transport-agnostic
Models                   -> Contact, Message, Channel, DeviceInfo, Advert, PathInfo
Store                    -> observable state for the UI (@Observable), SQLite persistence later
UI (SwiftUI)             -> NavigationSplitView: sidebar (Contacts/Channels/Neighbours), chat detail

Tests:
RadioTwin                -> digital twin of the radio on top of MockTransport, replies with fictional data in layouts confirmed on the radio
SpecRunner               -> reads Specs/, runs GIVEN/WHEN/THEN, compares text with a readable diff
Printers                 -> text projections of the Store (status, contacts, neighbours, chat, radio receives)
```
- `MeshCoreClient` uses async/await; incoming events as `AsyncStream`.
- No protocol logic in views.
- BLE: CoreBluetooth, no external dependencies.

## Project requirements
- macOS 14+, Swift 5.10+/6, SwiftUI.
- Entitlement: App Sandbox with `com.apple.security.device.bluetooth`.
- Info.plist: `NSBluetoothAlwaysUsageDescription`.
- Separate Swift Package `MeshCoreKit` for codec + client (testable without UI), imported by the app.

## Features — v0.1 (BLE)
1. Scan for devices exposing the Nordic UART Service, connect/disconnect with visible status, PIN pairing, automatic reconnection to the last device.
2. Companion startup sequence (see spec) and device info (name, public key, frequency/radio params, battery if available).
3. Contact list (name, type: companion/repeater/room server, last advert, path length, position if present).
4. Chat: direct messages to a contact + public channel; real-time receive, send/delivery status.
5. Send **zero-hop** and **flood** adverts from dedicated buttons.
6. **Neighbours** view: contacts whose last advert arrived with path 0, with SNR/RSSI if available.
7. Raw frame log panel (hex + decoding) for debugging.

## Features — v0.2
- Menu bar icon with connection status and unread count.
- macOS notifications with quick reply.

## Features — v0.3 (ideas, do not start without confirmation)
- Chain view of a path (You → R1 → R2 → Dest); ambiguous hashes marked with "?".
- MapKit map of nodes with coordinates; dashed segments where position is missing.
- SQLite history of adverts/SNR/paths, with charts.
- MCP server so Claude can read/send messages.

## Tests: executable specifications ("Tests as Data")
We follow https://martinfowler.com/articles/tests-as-data.html. **Read `Specs/README.md` first**: it defines the format and the vocabulary.

- `Specs/` is the contract with me. **Do not modify files in `Specs/` on your own initiative**: propose the change and wait for my OK. Never change a scenario to make a test pass.
- Cycle for each feature: pick the red scenario → write the minimum code to make it pass → refactor → all scenarios green.
- Scenarios are black box: the UI is bypassed, the runner drives the `Store`/`MeshCoreClient` as the UI would and prints state through the printers. XCUITest only for a few smoke tests of the main flows.
- Two runners over the same data:
  - `swift test` → SpecRunner with RadioTwin: all scenarios + codec tables. **Run after every change.**
  - `MESHMAC_DEVICE=<name> swift test --filter Hardware` → only `TAGS hardware` scenarios, on the Heltec V4 over BLE. I run this one.
- The RadioTwin must not invent the protocol: layouts come from the official spec and the firmware source (cited), confirmed live on the radio with `verify`/`verify-send` (see `Specs/README.md`, "Oracle"). Test data is fictional.
- Runner error messages: file, scenario, line, and expected/actual diff.
- Free-form unit tests for internal code are fine, but they do not replace scenarios.

### Non-negotiable: executable scenarios drive the code
- Every scenario in `Specs/` must be **executable** by the runner: no scenario counts as done unless `swift test` actually runs it.
- Work **one scenario at a time**: make it run and fail (red), write the minimum code to make it pass (green), refactor, then move on to the next.
- Scenarios are **acceptance tests**, independent of the implementation: they must still hold if the software underneath is rewritten, even with other technologies. Only `MeshMacAdapter` knows the app; `SpecKit` never imports app code. Unit tests live in separate targets and the "Unit Tests" scheme, never mixed with the "Scenarios" scheme. See `docs/testing.md`.
- **Claude must not change any test (scenarios, codec tables, captures, or the runner's comparison semantics) without explicit approval from me.** If a test looks wrong, stop, explain why, and propose the change; never weaken, skip, or rewrite a test to get green.

## Initial work order
1. `MeshCoreKit` package + `.scenario` parser + SpecRunner with printers (with tests for the parser itself).
2. `meshcore-cli-swift` CLI: BLE connection, `scan`, `info`. (Done.)
3. FrameCodec from spec + firmware, codec tables with fictional data, `verify` (listen-only) to confirm layouts on the radio.
4. RadioTwin → turn scenarios 01…05 green one at a time.
5. SwiftUI UI on top of the already-tested Store.

## Debugging on the real radio
- MeshMac writes a privacy-safe diagnostic log to Apple's unified log (`Sources/MeshCoreKit/Diagnostics.swift`):
  Bluetooth events, frame types and sizes, timings, errors. Read it with `scripts/logs.sh [15m]` when the user
  reports a problem with a time. Never log message text, names (not even the radio's), keys, positions, paths or
  payload bytes; only values built from codes, sizes and error codes are `privacy: .public`.

## User guide (keep it current)
- `docs/user-guide.md` is the user documentation: short, task-by-task ("To… / Do this" tables), low cognitive load.
- **Every change a user can see** (new feature, renamed button or menu, new shortcut, changed behaviour, new
  transmission) updates the guide **in the same commit** as the code. A feature is not done until the guide says how to
  use it. Also update the README's "What it does" list when a feature is new.
- Check the guide against the code (labels, shortcuts, defaults), not from memory. Fictional names only (Rocca, Colle).
- If something transmits, add it to the guide's "What sends something over the air" table.

## Way of working
- Before writing code for a step, propose a short plan and wait for confirmation.
- Small commits, one topic per commit; changes to `Specs/` in separate commits.
- Do not touch radio configuration (frequency, power, etc.) unless I explicitly ask. The app's settings panel may change a
  setting only when I press Apply and confirm that change in the UI, and it reads the setting back afterwards; Claude
  never changes radio settings itself (also not through the CLI).
- **Privacy:** never write data about other nodes (names, keys, positions, messages) to disk, nor the name and key of my own radio. Tools filter before writing.
  - **One exception, chat history (decided 2026-12-02):** the app may store messages of: direct messages with me, my own channel messages, and channels I mark "keep history". Local only (never synced or sent), encrypted on disk with the key in the macOS Keychain, deleted after 30 days, with "delete history" per chat and for everything. Messages only (sender name, text, times): never packets, paths, positions, keys or contact lists. Everything else stays in memory.
- **Airtime:** the mesh is shared. No transmission (messages, adverts) without my explicit go for that occasion; keep them to a minimum.
- Code, comments, commits and docs are in English.
