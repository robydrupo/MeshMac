# MeshMac — Architecture

Status: current (v0.1, December 2026). Complements `CLAUDE.md` (rules) and `docs/testing.md` (test design).
Diagrams are [Mermaid](https://mermaid.js.org): they render on GitHub, in VS Code
(with the "Markdown Preview Mermaid Support" extension), and in most Markdown editors.

## 1. Goals and constraints
- Native macOS 14+ app, Swift 6, SwiftUI, no external dependencies.
- An iOS 17+ app, **Mesh iOS**, for personal use (signed with a free Personal Team, no App Store), shares the same core.
- Talks to a MeshCore Companion radio (BLE firmware) over the Nordic UART Service.
- Protocol logic is testable without UI and without the radio.
- The protocol is never invented: byte layouts come from the official spec, checked against real captures.

## 2. Modules

```mermaid
flowchart TB
    subgraph App["MeshMac.app (built by scripts/make-app.sh)"]
        UI["SwiftUI views<br/>NavigationSplitView"]
    end

    subgraph Pkg["Swift package MeshCoreKit"]
        Store["MeshStore<br/>@Observable state"]
        Kit["MeshCoreKit<br/>Transport · FrameCodec · MeshCoreClient · Models"]
        CLI["meshcore-cli-swift<br/>(executable)"]
        SpecKit["SpecKit (generic engine)<br/>Parser · Runner · Comparator · test generator"]
        Adapter["MeshMacAdapter<br/>TwinWorld · Printers · RadioTwin · MockTransport"]
        Acc["AcceptanceTests<br/>(generated from Specs/scenarios)"]
        Unit["Unit test targets<br/>SpecKitTests · …"]
    end

    UI --> Store
    UI -. "demo mode" .-> Adapter
    Store --> Kit
    CLI --> Kit
    Adapter --> Store
    Adapter --> SpecKit
    Acc --> Adapter
    Unit --> SpecKit
```

| Target | Responsibility | Depends on |
|---|---|---|
| `MeshCoreKit` | Transport protocol + `BLETransport`, `FrameCodec`, `MeshCoreClient`, Models | — |
| `MeshStore` | Observable app state: connection policy, contacts, chats, neighbours, message status | MeshCoreKit |
| `SpecKit` | Generic Tests-as-Data engine: parser, scenario model, comparator, runner, test generator | — |
| `MeshMacAdapter` | The only bridge from scenarios to the app: `TwinWorld`, printers, `RadioTwin`, `MockTransport` | SpecKit, MeshStore |
| `AcceptanceTests` | One generated test per scenario (build plugin `AcceptanceTestsGenerator`) | MeshMacAdapter |
| `meshcore-cli-swift` | Read-only tool: `scan`, `info`, `check`, `channels`, `verify` (verdicts only) | MeshCoreKit |
| `MeshMac` | SwiftUI UI only, no protocol logic: chats, Signal window, Settings (⌘,), Packets and frames, node details. Demo mode (`--demo`) runs it on `TwinWorld` with a scripted fictional mesh | MeshStore; MeshMacAdapter and SpecKit for demo mode only |
| `MeshStoreTests` | Unit tests: history encryption, chat presentation, contact filters | MeshStore |

`scripts/make-app.sh` turns the `MeshMac` executable into a signed, sandboxed `MeshMac.app`
(`packaging/`: Info.plist, icon, entitlements for App Sandbox, Bluetooth and outgoing network for map tiles).
No separate Xcode project is needed; `Package.swift` opens directly in Xcode.

### Two platforms, one core
`MeshCoreKit` and `MeshStore` build for macOS and iOS and hold all behaviour; the scenarios test them, so they cover
both apps. `scripts/check-ios.sh` builds the core for iOS: run it next to `swift test`.
Planned, one step at a time:
- `MeshUI`: SwiftUI views shared by both apps (no AppKit/UIKit; small platform shims in one file).
- `MeshMac`: macOS shell only: app, windows, menus and shortcuts, Settings scene, split-view layout.
- `iOS/` Mesh iOS: a small Xcode project with the iOS shell (tabs, navigation, Info.plist, background Bluetooth).

A shell only does layout and platform plumbing; anything both apps need goes into `MeshStore` or `MeshUI`.

## 3. Layers and data flow

```mermaid
flowchart LR
    UI["UI / SpecRunner"] -- "intents<br/>(connect, send, advert)" --> Store
    Store -- "async calls" --> Client["MeshCoreClient<br/>(actor)"]
    Client -- "ClientEvent<br/>AsyncStream" --> Store
    Client -- "Command → encode → Data" --> T["Transport"]
    T -- "TransportEvent<br/>AsyncStream (frame Data, …)" --> Client
    T --- BLE["BLETransport<br/>CoreBluetooth"]
    T --- Mock["MockTransport<br/>+ RadioTwin"]
```

### Transport
- `connect(name)`, `disconnect()`, `send(Data)`; `events: AsyncStream<TransportEvent>`.
- Events: `deviceVisible(name)`, `connected(name)`, `frame(Data)`, `disconnected(reason)`, `bluetoothState(...)`.
- One frame = one write to RX / one notification on TX. No protocol knowledge.

### FrameCodec
- Pure functions between bytes and the semantic enums `Command` (app → radio), `Response` and `Push` (radio → app).
- Semantic names (`send_text`, `send_channel`, `send_advert`, …) are shared with the `radio receives` printer.
- Byte layouts are added **only** from approved captures, checked against https://docs.meshcore.io/companion_protocol/.

### MeshCoreClient (actor)
- Request/response correlation: one command in flight, its response awaited.
- Separates pushes from responses and republishes everything as `ClientEvent`.
- Runs the companion startup sequence (see §4).

### MeshStore (`@MainActor @Observable`)
- The only source of truth for UI and printers.
- Holds connection state, contacts, neighbours, chats and per-message status.
- Files: `MeshStore.swift` has the class, all its stored state, connecting and the events from the radio;
  `MeshStore+<topic>.swift` hold one topic each as extensions (Channels, Links, History, Reactions, Echoes, Packets,
  Paths, Map, Ping, Signal, Settings, Drafts). Extensions cannot hold stored properties, so a topic's state is in
  `MeshStore.swift` under "State used by the topic files". Public value types are in `StoreTypes.swift`.

## 4. Startup sequence

```mermaid
sequenceDiagram
    participant S as Store
    participant C as MeshCoreClient
    participant R as Radio
    S->>C: connect(name)
    C->>R: app start
    R-->>C: self info (name, public key, radio params)
    C->>R: device query
    R-->>C: device info (protocol version, model, ...)
    Note over C: refuse firmware older than protocol 3 (1.4)
    C->>R: get device time
    R-->>C: radio clock (ages of "last heard")
    C->>R: get contacts
    R-->>C: contacts start, contact × N, end of contacts
    C-->>S: connected radio
    S->>R: get channel 0…max (names and keys, kept in memory)
    S->>R: get stats radio (if protocol ≥ 8: airtime baseline)
    S->>R: sync next message (until none left)
```

Byte layouts and sources for every step are in `Specs/codec/frames.md`.

## 4a. Capabilities (firmware versions)

The radio reports its companion protocol version in DEVICE_INFO (`FIRMWARE_VER_CODE`). `Capabilities` maps it to
the features MeshMac may use; the version of each feature is the first companion release containing its commands
(from the firmware history). The app never sends a command the radio does not know (older firmware answers
`ERR_CODE_UNSUPPORTED_CMD`), and the UI explains what an older radio lacks.

| Feature | Protocol | First release |
|---|---|---|
| Minimum: messages with SNR, ping (trace), device clock | 3 | 1.4.0 |
| Location sharing, auto-add on/off | 4 | 1.5.0 |
| Battery | 6 | 1.7.1 |
| Airtime limit | 7 | 1.7.3 |
| Discovery, airtime/noise/packet stats, auto-add rules | 8 | 1.10–1.12 |
| Path hash size | 10 | 1.14.0 |
| Default region (flood scope) | 11 | 1.15.0 |

Board-specific facts the protocol does not report are handled by model name ("board quirks"): the Heltec V4's
low-noise amplifier (about +18 dB on noise floor and RSSI) is subtracted for display and rating.

## 5. Connection state machine

```mermaid
stateDiagram-v2
    [*] --> Disconnected
    Disconnected --> Connecting: user connects X
    Connecting --> Connected: startup done
    Connecting --> Disconnected: failure
    Connected --> Reconnecting: radio disconnects
    Reconnecting --> Connecting: X visible again
    Connected --> Disconnected: user disconnects
    Reconnecting --> Disconnected: user disconnects
```

Printed by the `status` projection as:
`Disconnected` · `Connecting to X…` · `Connected to X` · `Reconnecting to X…`.

A user-initiated disconnect clears the "last device" so a later `visible` event does not reconnect
(scenario 01, "A user-initiated disconnection does not reconnect").

## 6. Message lifecycle

```mermaid
stateDiagram-v2
    [*] --> NotSent: send while disconnected
    [*] --> Sent: send accepted by radio
    Sent --> Delivered: delivery ack received
    NotSent --> [*]
    Delivered --> [*]
```

Printed in chats as `[sent]`, `[delivered]`, `[not sent: radio not connected]`.
On the wire the ack is matched by an ack code returned when sending, not by text.

## 7. Concurrency model
- `MeshCoreClient` is an `actor`; `MeshStore` is `@MainActor`.
- Events flow as `AsyncStream`; no callbacks into views.
- Tests need determinism: the in-process pipeline exposes a way to wait until all queued
  frames and events are processed (see `docs/testing.md`), instead of sleeping.

## 8. Protocol findings (firmware companion-v1.18.0)
1. **Neighbour SNR**: the `ADVERT` push (0x80) carries only the public key. Every received packet also
   produces `LOG_RX_DATA` (0x88: SNR, RSSI, raw packet; `Dispatcher.cpp:199`). The SNR and hop count of a
   heard advert come from that raw packet, which needs a raw mesh packet parser (step 4, scenario 05).
   `GET_ADVERT_PATH` (0x2A) also returns the hop path of the last advert from a key, without SNR.
2. **New-node adverts**: a node not yet in contacts arrives as `NEW_ADVERT` (0x8A, full contact layout);
   a known one as `ADVERT` (0x80, key only), so the app re-reads that contact.
3. **Delivery ack**: `SEND_TXT_MSG` returns `SENT` with a 4-byte expected ack; delivery arrives as
   `SEND_CONFIRMED` (0x82: same 4 bytes + round trip ms). Scenarios match by text; the twin keeps the mapping.
4. **Spec page vs firmware**: `SEND_CHANNEL_TXT_MSG` is answered with `OK`, not `SENT`; `SEND_CONFIRMED`
   is 4+4 bytes, not a 6-byte ack. The codec follows the firmware.
5. **Path length byte**: bits 7-6 = hash size - 1, bits 5-0 = hops; `0xFF` = unknown (contact) or
   direct (received message).
6. **Queued messages**: `SYNC_NEXT_MESSAGE` removes a message from the radio's queue. Tools that only
   observe (e.g. `verify`) must not call it.
7. **Recognising my own packets without decrypting others'**: channel text is AES-128-ECB with a 2-byte
   HMAC-SHA256 MAC (`Utils.cpp:85-145`). The app re-encrypts what it sent (or what the radio delivered) and compares
   bytes with packets heard: copies of my messages ("repeated by"), the packet of a received message (its path).
   Adverts carry the sender's key in clear, so copies of my flood advert are matched by key.
8. **Paths**: each repeater appends its ID (first 1–3 bytes of its key) to a flood packet's path
   (`Mesh.cpp:348-349`): the first ID heard me, the last is the one I heard. Direct-routed packets consume their path.
9. **Regions**: a region-scoped packet carries a 2-byte transport code, HMAC-SHA256 of the payload keyed with
   SHA-256("#<region>")[:16] (`TransportKeyStore.cpp`, `RegionMap.cpp`). The app checks candidate regions against
   the codes it hears.
10. **Frame size**: the radio hands a message to the app in at most 176 bytes (`MAX_FRAME_SIZE`); longer channel
    texts arrive truncated.
11. **Settings**: setters answer `OK`; `SET_OTHER_PARAMS` sets four options at once, so changes are applied one after
    another, each from values read back after the previous one.
