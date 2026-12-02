# MeshMac — Test design ("Tests as Data")

Complements `Specs/README.md` (format and vocabulary, owned by the customer) and `docs/architecture.md`.

## 1. Principles
- Scenarios in `Specs/` are the contract. They are only changed with the customer's approval.
- Every scenario must be **executable**: `swift test` runs it, or it does not count.
- One scenario at a time: red → minimum code → green → refactor.
- Black box: scenarios drive the Store as the UI would and read state through printers.

### Acceptance tests are not unit tests
Scenarios are **acceptance tests**: they describe behaviour in the customer's words and never mention
classes, methods, or bytes. They must survive a complete rewrite of the software underneath, even in
another language or framework: only the adapter is rewritten, the `.scenario` files stay as they are.

```mermaid
flowchart LR
    subgraph Stable["Survives any rewrite"]
        Specs["Specs/scenarios<br/>(text)"]
    end
    subgraph Engine["SpecKit (generic engine)<br/>depends on nothing in the app"]
        Parser["Parser + model"] --> Runner["SpecRunner"]
        Comparator
    end
    subgraph Adapter["MeshMacAdapter<br/>the only code that knows the app"]
        World["TwinWorld"]
        Printers
        Twin["RadioTwin"]
    end
    subgraph App["Current implementation"]
        Store["MeshStore"] --> Kit["MeshCoreKit"]
    end
    Specs --> Parser
    Runner -- "SpecWorld protocol" --> World
    World --> Store
    Printers --> Store
```

Consequences:
- `SpecKit` has its own vocabulary types (e.g. `NodeType`), never the app's.
- Unit tests (parser, codec, client, …) test internal code. They live in separate test targets and
  a separate Xcode scheme, and never replace a scenario.

| Kind | Targets | Xcode scheme | Command line |
|---|---|---|---|
| Acceptance (scenarios) | `AcceptanceTests` | **Scenarios** | `swift test --filter AcceptanceTests` |
| Unit | `SpecKitTests` (later: codec, client, …) | **Unit Tests** | `swift test --filter SpecKitTests` |
| Everything | all | `MeshCoreKit-Package` | `swift test` |

### One named test per scenario
The `AcceptanceTestsGenerator` build plugin reads `Specs/scenarios` on every build and generates one
Swift Testing suite per file and one test per `SCENARIO`, titled with the scenario's own text.
A generated test only names the scenario (file + line); its steps are read from the text file when
the test runs. In Xcode, select the **Scenarios** scheme: the Test navigator shows
`01-connection › Connect to a visible radio`, etc. Run all (⌘U), one file, or one scenario (▶︎).
The first build asks to "Trust & Enable" the plugin.

## 2. Pieces

```mermaid
flowchart LR
    Files["Specs/scenarios/*.scenario"] --> Parser
    Parser --> Model["Scenario model<br/>givens + steps (with line numbers)"]
    Model --> Runner["SpecRunner"]
    Runner -- "user actions" --> Store["MeshStore"]
    Runner -- "radio events" --> Twin["RadioTwin"]
    Store <--> Client["MeshCoreClient"]
    Client <--> Mock["MockTransport"]
    Mock <--> Twin
    Store --> Printers
    Twin -- "commands received" --> Printers
    Printers -- "actual text" --> Diff["Comparator<br/>(columns, * wildcard)"]
    Model -- "expected text" --> Diff
    Diff --> Report["file:line, scenario, expected/actual diff"]
```

| Piece | Role |
|---|---|
| Generator | Build plugin: one named Swift test per scenario (see §1). |
| Parser | `.scenario` text → `Scenario` values. Rejects unknown vocabulary and a `WHEN` with no following `THEN`. |
| SpecRunner | Builds the world from `GIVEN`s, executes `WHEN`s, checks `THEN`s. |
| Printers | Text projections: `status`, `device`, `contacts`, `neighbours`, `chat …`, `radio receives`. |
| Comparator | Splits lines on 2+ spaces into cells, `*` matches any cell, produces a readable diff. |
| MockTransport | In-memory `Transport` wired to the twin. |
| RadioTwin | Radio state from `GIVEN radio`; replies with frames built by the codec from capture-derived layouts; records received commands. |

## 3. Running a scenario

```mermaid
sequenceDiagram
    participant R as SpecRunner
    participant S as MeshStore
    participant T as RadioTwin
    participant P as Printers
    R->>T: GIVEN radio (device, contacts)
    R->>S: GIVEN app connected / disconnected
    loop each step
        alt WHEN user …
            R->>S: intent (connect, send, …)
        else WHEN radio …
            R->>T: event (visible, advert, message, …)
        end
        R->>R: wait until pipeline is idle
        opt THEN projection
            R->>P: print projection
            P-->>R: actual lines
            R->>R: compare with expected, record diff
        end
    end
```

- `radio receives` shows commands received **since the last `WHEN`**.
- "Wait until idle" means: transport queue empty, client inbox empty, store updated. No sleeps.

## 4. Two runners, same data

```mermaid
flowchart TB
    Specs["Specs/scenarios"] --> Fast["Fast runner (swift test)<br/>MockTransport + RadioTwin<br/>all scenarios"]
    Specs --> HW["Hardware runner<br/>MESHMAC_DEVICE=… swift test --filter Hardware<br/>BLETransport, TAGS hardware only"]
    Codec["Specs/codec/*.md"] --> Fast
```

- The hardware runner cannot impose `GIVEN radio`; it substitutes `MeshCore-Base` with `$MESHMAC_DEVICE`
  and checks `THEN`s as "eventually, within a timeout".
- Codec tables: each row decodes `hex` and compares with `meaning`; app → radio rows are also re-encoded.

## 4a. Practices that keep the tests honest
- **Mutation checks:** after a feature passes, the code is deliberately broken in a few targeted ways (wrong order,
  missing check, off-by-one). Each mutation must make a scenario fail; a mutation that survives means a scenario is
  too weak, and it is strengthened (with the customer's approval) before moving on.
- **Independent expected bytes:** codec and crypto rows are generated by separate Python encoders written from the
  firmware source (standard `hashlib`/`hmac`/`cryptography`), never by the app's own code. Where the twin must use
  the app's code (e.g. encryption), these rows are the real check.
- **Older firmware:** the twin can play any protocol version (`device … firmware=<n>`) and refuses newer commands as
  the real firmware does, so behaviour on older radios is tested without old hardware.
- **Fictional data only:** test data never uses real node names, places, coordinates or radio identities.

## 5. Where the protocol truth comes from

```mermaid
flowchart LR
    Radio["Heltec V4"] -- "record" --> Cap["Specs/captures/*.log"]
    Cap -- "customer review" --> Approved["approved capture"]
    Approved --> Table["Specs/codec/frames.md rows"]
    Spec["Official spec"] -. "check codes" .-> Table
    Table --> Codec["FrameCodec"]
    Codec --> Twin["RadioTwin replies"]
```

Until the first captures are approved, the codec is empty and protocol scenarios stay red
(running, with readable diffs). That is the expected state after step 1.
