# MeshMac — Architecture

Status: approved direction (2026-12-01). Complements `CLAUDE.md` (rules) and `docs/testing.md` (test design).
Diagrams are [Mermaid](https://mermaid.js.org): they render on GitHub, in VS Code
(with the "Markdown Preview Mermaid Support" extension), and in most Markdown editors.

## 1. Goals and constraints
- Native macOS 14+ app, Swift 6, SwiftUI, no external dependencies.
- Talks to a MeshCore Companion radio (BLE firmware) over the Nordic UART Service.
- Protocol logic is testable without UI and without the radio.
- The protocol is never invented: byte layouts come from the official spec, checked against real captures.

## 2. Modules

```mermaid
flowchart TB
    subgraph App["MeshMac.app (Xcode project, step 5)"]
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
| `meshcore-cli-swift` | BLE connect, device info, contacts, `record` captures | MeshCoreKit |
| `MeshMac` (executable, now) | SwiftUI UI only, no protocol logic. Development build: SwiftPM executable with embedded Info.plist, no sandbox | MeshStore |
| `MeshMac.app` (later) | The same UI in a sandboxed Xcode app project (entitlements, notifications) | MeshStore |

The app lives in a small Xcode project that imports the package, because SwiftPM alone cannot
produce a sandboxed `.app` with entitlements (`com.apple.security.device.bluetooth`).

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

## 4. Startup sequence (to be confirmed against spec + captures)

```mermaid
sequenceDiagram
    participant S as Store
    participant C as MeshCoreClient
    participant R as Radio
    S->>C: connect(name)
    C->>R: app start
    R-->>C: self info (name, public key, radio params)
    C->>R: device query
    R-->>C: device info (firmware, ...)
    C->>R: get contacts
    R-->>C: contacts start
    R-->>C: contact × N
    R-->>C: end of contacts
    C->>R: sync next message (until none left)
    C-->>S: connected + device + contacts
```

Exact command names and codes are filled in from the spec and the first captures. Nothing above is a byte-level claim.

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
