# Specs — MeshMac executable specifications

"Tests as Data" approach (Matteo Vaccari, martinfowler.com/articles/tests-as-data.html):
acceptance tests are **data in text files**, written in the user's language;
the logic lives in a single **runner**. These files are the contract between me (the customer) and Claude Code.

## Rules
1. I approve the files in `Specs/`. Claude Code may **propose** changes but does not apply them without my OK
   (see `.claude/settings.json`). Every change to Specs goes in a separate commit.
2. New feature = scenario first (red), then code (green). Never change a scenario to make a test pass.
3. Black box: scenarios describe what the user sees and what the radio receives, never Swift classes or methods.
4. Every `WHEN` must be followed by at least one `THEN`: otherwise the runner fails.
5. Small vocabulary: if a new step is needed, add it below before using it.

## Layout
```
Specs/
  scenarios/*.scenario   app behaviour (state + actions + expected projections)
  codec/*.md             frame <-> meaning tables (filled from real captures)
  captures/*.log         BLE sessions recorded from the real radio, reviewed by me ("approved logs")
```

## `.scenario` format
```
SCENARIO <title>
TAGS <tag> ...                     # optional: hardware, slow, ...

GIVEN radio                        # initial state of the radio's digital twin
  device name=<name> key=<short hex> [freq=<MHz>] [lat=<deg> lon=<deg>] [model=<model, _ for spaces>] [firmware=<protocol version>]
                                   # freq default 869.618; lat/lon = my position; model as in DEVICE_INFO;
                                   # firmware default 14 (older versions refuse newer commands)
  contact <name> type=<companion|repeater|room> path=<n> [lat=<..> lon=<..>] [heard=<n>m|h|d] [key=<short hex>] [via=<repeater>[,…] [ids=<n> bytes]]
                                   # heard = how long ago the radio last heard it (default: just now)
                                   # ids = bytes per repeater ID on its route (1, 2 or 3; default 1)
  queued channel message from=<name> "<text>"   # waiting in the radio's queue (public channel)
  drops the link after the next message         # it receives (and transmits) the next message, then the link drops before its answer
  drops the link during the next message        # it receives (and transmits) the next message, but the link drops before the write completes
  fails the first reconnection                   # the first attempt to reconnect after a disconnection fails; later ones work
  misses the next stats request                  # it does not answer the first GET_STATS after the GIVEN steps; later ones work
  answers the next stats request late            # it answers the first GET_STATS after the GIVEN steps only after the app has given up, just before its answer to the next command
  settings [airtime=<factor>] [share-location=yes|no] [max-contacts=<n>] [max-channels=<n>] [region=<name>] [replace-oldest=yes|no]   # defaults 1.0, no, 350, 40, none, no (replace-oldest = autoadd_config bit 0)
  packets received=<n> errors=<n>  # the radio's packet counters since boot (each packet heard adds one received)
  airtime tx=<s> rx=<s> [noise=<dBm>]   # the radio's airtime counters since boot (seconds); noise floor (default -118)
  channel <slot> <name> [key=<32 hex>]   # a channel slot in use (slot 0 is always Public); "#name" = hashtag key
  send timeout=<n>s                # the timeout the radio gives for each direct message it sends (default 5 s)
GIVEN app connected                # skip connection: client already connected to the radio
GIVEN app disconnected

WHEN user <action> [arguments]     # user actions (see list)
WHEN radio <event> [arguments]     # events coming from the radio (see list)
WHEN time passes <n> min|s         # the clock advances, for both the app and the radio

THEN <projection>                  # expected text, compared line by line
  <expected lines>
```
- Columns in projections are separated by **two or more spaces**.
- `*` in a cell = any value (useful for hardware tests); `<field>=*` = that field with any value (e.g. a random key).
- Lines starting with `#` are comments.
- `\n` inside quoted text is a newline (e.g. a reaction `"@[Marco]👍\nj43vgphk"`), in arguments and expected lines.
- A `THEN` with no lines means "empty" (e.g. the radio receives nothing, no neighbours).

### User actions
| Action | Arguments |
|---|---|
| `scans` | — (looks for radios nearby) |
| `connects` | `<BLE device name>` |
| `disconnects` | — (the link drops and the radio is out of reach until `visible` again) |
| `removes contact` | `<name>` (the radio forgets a contact, e.g. deleted from the phone app) |
| `drops the link` | — (the link drops; the radio is still in reach but is not seen in a scan) |
| `opens chat` | `<contact>`, `public channel` or `channel <name>` |
| `leaves the app` / `comes back to the app` | — (MeshMac goes to the background, or its window is minimized; then it is in front again) |
| `scrolls up` / `scrolls to the latest` | — (in the open chat: away from the newest messages, or back down to them) |
| `sends` | `"<text>"` (in the open chat) |
| `resends` | `"<text>"` (my direct message with that text in the open chat, not yet delivered: the same message again, as the next attempt) |
| `sends advert` | `zero-hop` or `flood` |
| `opens neighbours` | — |
| `replies to` | `<name>` (puts `@[name] ` in the open chat's message box) |
| `types` | `"<text>"` (appends to the open chat's message box), or `<n> characters` (n letters) |
| `picks` | `<name>` (chooses a mention suggestion) |
| `sends the draft` | — (sends the message box and empties it) |
| `adds channel` | `#<name>` (hashtag: key from the name) or `<name> key=<32 hex>` (a private channel someone shared), confirmed |
| `creates channel` | `<name>` (a private channel with a new random key), confirmed |
| `removes channel` | `<name>`, confirmed |
| `filters the map to` | `heard directly`, `all heard` or `everything` (default) |
| `reacts to` | `<sender> "<text>" with <emoji>` (on that message in the open chat; `me` for my own messages) |
| `pings` | `<name>` (a trace along its route and back), `path of last message <contact>` / `public channel` / `channel <name>` (a trace along the repeaters that message came through and back), or `route <name>[,<name>…]` (through the repeaters the user picked, in order, and back the same way); the app asks for confirmation first |
| `finds the weak link` | — (after a ping with no answer: pings shorter pieces of its route; the app asks for confirmation first) |
| `opens radio settings` | — (reads the radio's settings; nothing is changed) |
| `applies` | a confirmed change: `airtime limit <p>%`, `location sharing on\|off`, `transmit power <n> dBm`, `auto-add all` or `auto-add <companions,repeaters,rooms,sensors> up to <n> hops`, `when full replace the oldest` or `when full stop adding`, `path hash size <n> byte(s)`, `default region <name>\|none` |
| `applies together` | `<change>; <change>; …` (several changes confirmed at once, applied one after another) |
| `opens spot finder` / `closes spot finder` | — (live readings every 3 s while open) |
| `restarts the app` | — (the app reloads its stored history and reconnects to the last radio) |
| `keeps history of` | `channel <name>` or `public channel` (mark a channel "keep history") |
| `closes conversation` | `<contact>` (hides it from Direct Messages until its next message; the history stays) |
| `deletes history of` | `<contact>`, `public channel` or `channel <name>` |
| `opens link` | `"<meshcore:// link>"` (clicked in a message or opened from another app: the app shows what it would add, nothing is written) |
| `accepts the link` | — (adds what the open link offers) |
| `sets channel region` | `<channel> #<region>` or `<channel> none` (kept on this Mac: my messages in that channel go out with that region, everything else with the radio's default region; nothing is sent to the radio until a message) |
| `discovers nearby repeaters` | — (sends one zero-hop discovery request; the app asks for confirmation first) |

### Radio events
| Event | Arguments |
|---|---|
| `visible` | `<BLE device name>` (shows up in the scan) |
| `disconnects` | — |
| `advert` | `<name> type=… path=<n> [via=<repeater>[,…]] [snr=…] [lat=… lon=…]` (`path` = hops the advert travelled; `via` names those repeaters, as many as `path`) |
| `replaces contact` | `<name>` (the radio's list was full: it replaced that contact with a new node and tells the app) |
| `reports the contact list is full` | — (the radio could not add a new node: list full, "replace the oldest" off) |
| `path learned` | `<name> path=<n>` (the radio found a route to that contact) |
| `discovery answer` | `from=<repeater> heard-me=<snr> snr=<snr>` (a repeater answers my discovery: how well it heard me, how well I heard it) |
| `overhears discovery answer` | same arguments (an answer to someone else's discovery) |
| `airtime` | `tx=<s> rx=<s> [noise=<dBm>]` (the radio's airtime counters move to these values) |
| `hears my ping` | `snr=<x>[,<y>…]` (a copy of my last ping, overheard as passed on by a repeater: the SNRs it carries, one per hop so far) |
| `hears someone else's ping` | `snr=<x>[,<y>…]` (the same, for a trace with another tag) |
| `ping answer` | `snr=<x>,<y>,…` (my ping came back: the SNR at each hop, then mine) |
| `packets` | `received=<n> errors=<n>` (the radio's packet counters move to these values) |
| `hears packet` | `snr=<x> [to=me]` (a direct message relayed one hop, between other nodes or, with `to=me`, addressed to me) |
| `hears my message` | `"<text>" via=<repeater>[,<repeater>…]` (a copy of my last channel message with that text, in the channel I sent it to, passed on by those repeaters in that order) |
| `hears my advert` | `via=<repeater>[,…]` (a copy of my last flood advert, passed on by those repeaters in that order) |
| `hears public message` | `from=<name> "<text>" [via=<repeater>[,…] [ids=<n> bytes]] [snr=<x>] [channel=<name>] [scoped=yes \| region=<name>]` (someone else's channel message, passed on by those repeaters; no `via` = heard straight from the sender; default channel Public; a channel the radio does not have is heard but not delivered; `scoped=yes` = region-scoped with a fictional code, `region=<name>` = scoped with that region's real code; `ids` = bytes per repeater ID in its path, 1, 2 or 3, default 1). Hearing the same message again delivers nothing new (the radio drops duplicates) |
| `message` | `from=<contact> "<text>" [hops=<n> \| via=<repeater>[,…] \| route=direct] [snr=<x>]` (a direct message; `via` = it came by flood through those repeaters, in order, and the radio heard its packet first; `route=direct` = it came over a known route). Same sender, text and clock second as before = another attempt of the same message |
| `channel message` | `from=<name> "<text>" [channel=<name>]` (default: Public) |
| `replaces channel` | `<slot> with <name>` (another app, e.g. on the phone, writes a different channel into that slot; the app sees it the next time it reads the channels) |
| `delivery ack` | `<message text>` (the ack of its latest attempt), or `for attempt <n> <message text>` (the ack of attempt n, 1 = the first send) |

### Projections (printers)
| Projection | What it prints, one line per item |
|---|---|
| `status` | connection status, e.g. `Connected to MeshCore-Base`; then `Contact list full: new nodes are not being added` after the radio reported a full list, until it adds a contact again |
| `devices` | `<BLE device name>` of each radio found while scanning (sorted by name) |
| `device` | `name  <name>` / `key  <short hex>` ... |
| `contacts` | `<name>  <type>  path <n \| unknown>` (sorted by name). `path` = hops of the route the radio uses to reach the contact, `unknown` if it has none. Adverts do not change it. |
| `neighbours` | `<name>  <type>  SNR <x>`: contacts whose **last advert** arrived with 0 hops, with that advert's SNR (sorted by SNR descending) |
| `channels` | `<slot>  <name>[  region #<region>]` for each channel slot in use, in slot order (`region` = the channel's own region, if set) |
| `chat <contact>` / `chat public channel` / `chat channel <name>` | `> <text>  [sent\|delivered]` for mine; a resent one is `[sent, attempt <n>]` (n = sends so far); a direct message with no delivery ack after the radio's timeout (of its latest attempt) is `[sent, not confirmed]` (or `[sent, attempt <n>, not confirmed]`), or `[sent, not confirmed, <contact> replied after it]` when the contact wrote after it; `< <sender>: <text>` for others. Public messages of mine add who passed them on: `[sent, repeated by <names>]` (first repeater on each copy's path, sorted; `A or B?` when an ID matches several; `an unknown repeater` when it matches none), or `[sent, no repeat heard here]` after 1 min without a copy heard by my radio. Reactions (Specs/codec/reactions.md) are not chat lines: matched ones are shown by `reactions`; one whose message is not in the chat is `< <sender> reacted <emoji> to a message from <name> that is not here` |
| `radio receives` | commands sent to the radio since the last `WHEN`, one per line, with semantic names (e.g. `send_text  to=Rocca  "hi"`; a resend adds `attempt=<n>` as sent to the radio, 0 = first, then `same timestamp` or `new timestamp` compared with the first send). The codec maps names to the official spec codes. A ping reads `send_trace  via <name>[, …]`, its route read in IDs of the size it declares, then `  <n>-byte IDs` when that size is not 1. A region override reads `set_flood_scope  key=<32 hex>`, its reset `set_flood_scope  none`. |
| `reception` | `heard  <n> packets in the last 10 min`, then `last  <age>  SNR <x>` or `last  never`, then any `warning  …` lines (60 min of silence; frequency, bandwidth or spreading factor different from EU/UK Narrow 869.618 MHz / 62.5 kHz / SF8) |
| `last heard` | `<name>  <age>` per contact (sorted by name): when the radio last heard it (advert, message or route). Editing a contact from a phone app also refreshes it. |
| `message details <contact>` / `public channel` / `channel <name>` | one line per incoming message: `<sender>: <text>  <details>`, details = `via <repeater> · <n> hop(s) · SNR <x>` (repeater named as in `chat`; `via` only for channel messages whose packet was heard), `direct from sender · SNR <x>` (0 hops) or `saved route · SNR <x>` (it came over a route saved by the sender: hops unknown) |
| `unread` | `<chat>  <count>` for each chat with unread incoming messages (`public channel`, `channel <name>` in slot order, then contacts by name); empty = nothing unread |
| `direct messages` | the sidebar's Direct Messages, newest conversation first: `<contact>`, then `  <n> unread` when it has unread messages |
| `new messages <contact>` / `public channel` / `channel <name>` | where that open chat's "new messages" mark is: `first  <chat line of the first unread message>` and `<n> new`; empty when there is no mark (nothing was unread when I opened it, or I left it since) |
| `direct repeaters` | `<repeater>  <n> packet(s)  SNR <avg>`: repeaters heard directly in the last 60 min (last ID of flood packets, zero-hop repeater adverts), by packets descending; unknown ones as `unknown repeater (ID <hex>)` |
| `farthest` | `<name>  <n> hop(s)  [<km> km]  <advert\|message>`: nodes heard since connecting, each at its fewest hops, top 5 by hops; km only when both positions are known |
| `activity` | `<type>  <n>` for packets heard in the last 10 min: adverts, channel messages, direct messages, acks, requests, responses, paths, other (only non-zero) |
| `discovery` | `waiting for answers`, `no repeaters answered` (after 1 min), or `<repeater>  they hear me <x>  I hear them <y>` per answer, by "they hear me" descending; unknown ones as `unknown repeater (ID <hex>)` |
| `airtime` | `measuring…` before the first minute, then `my airtime  <s> s in the last <n> min  <x>%  [(limit 10%)]`, `channel busy  <x>%`, `noise floor  <dBm> dBm  <good|ok|poor>` (good <= -113, ok <= -103, poor above; on a Heltec V4: `noise floor  <dBm> dBm reported  <dBm - 18> dBm at the antenna  <rating of the antenna value>`), and `warning  over the 10% duty-cycle limit for 869.4-869.65 MHz` when over it. Window: last 60 min, or since connecting |
| `packets` | every packet heard since connecting, in order: `<type>  <route>  [via <A › B> \| <n> hops left]  <details>  [copy <n>]` |
| `node <name>` | `<field>  <value>` lines, in this order, unknown ones left out: `type`, `key` (hex), `ID  <hex>  [shared with <names>]`, `route  direct \| unknown \| <n> hops: <A › B>` (from my side outward), `last heard  <age>`, `last advert  <n> hop(s)  SNR <x>`, `position  <lat>, <lon>  [<km> km away]`, `heard directly  <n> packet(s)  SNR <avg>` (last hour), `repeated my messages  <n>`, `discovery  they hear me <x>  I hear them <y>` |
| `message copies <contact>` / `public channel` / `channel <name>` | every copy heard of the last incoming message: per repeater heard directly, in the order first heard, `<repeater>  <n> cop(y/ies)`, then one line per copy, indented two spaces, `<A › B …>  SNR <x>` (its path, sender side first, repeaters named as in `chat`); a copy heard straight from the sender is `direct from sender  SNR <x>` |
| `message times <contact>` / `public channel` / `channel <name>` | the `chat` lines with the time in front: `<time>  <chat line>`; time = when the sender sent it (received) or when I sent it (mine), `HH:mm` today or `d MMM HH:mm` earlier, in UTC |
| `path of last message <contact>` / `public channel` / `channel <name>`, `path of packet <n>` | the repeaters a message (or the n-th packet in `packets`) came through, sender to me: `from <sender>` (when known), `<n>  <label>  [map: <choice>?]  [<lat>, <lon>]`, `me  [<lat>, <lon>]` |
| `route of <contact>` | the route my radio saved for that contact (the one my direct messages follow), from me outward: `me  [<lat>, <lon>]`, `<n>  <label>  [map: <choice>?]  [<lat>, <lon>]`, `to <contact>  [<lat>, <lon>]`; `(no route)` when the radio has none |
| `spot finder` | `noise floor  <dBm> dBm  <rating>`, `best repeater  <name>  SNR <x>  margin <m> dB` or `best repeater  none heard`, `repeaters heard  <n> in the last 5 min`, `packets  <n> received  <e> with errors [(<x>%)]` (since opened; share shown when anything was received) |
| `ping` | `waiting for <name>  [reached <repeater>]`, `no answer from <name>  reached <repeater>, lost after that` (a copy of the ping was overheard; `<repeater>` = the last one it told about) or `no answer from <name>  lost on the way out or back: the radio can't tell where` (nothing overheard), `<name> can't be pinged: …`, `can't ping this route: …`, or `<name> answered  round trip <s> s` then `<from> → <to>  SNR <x>  [weakest]` per hop (`weakest` on the lowest SNR, the first on a tie, only when the ping went through more than one repeater) |
| `weak link` | per piece: `<farthest repeater>  waiting \| answered  lowest SNR <x> \| no answer`, then `weak link  between <A> and <B>[, or a one-off loss: every shorter piece answered]`; or `nothing to find: …` |
| `contacts sync` | how the last connection loaded the contacts: `all contacts`, `changes since the last sync`, or `all contacts: the radio's count did not match` |
| `ping progress` | the route drawing: one line per hop of the last ping's route, `<from> → <to>  SNR <x>` or `<from> → <to>  not heard` (no answer, and no overheard copy told this hop). Nothing while waiting, nor after no answer when nothing was overheard: only the answer, or a copy, tells anything |
| `ping route choices` | the repeaters and room servers a route can be picked from, one per line: `<name>`, then `  heard directly` for a direct neighbour; those heard directly first, then by name |
| `ping history` | the last 5 finished pings, newest first: `<name>  answered  lowest SNR <x>` or `<name>  no answer` |
| `map` | nodes with a position, by name: `<name>  <type>  <lat>,<lon>  <direct \| n hops \| not heard since connecting>  heard <age>` (4 decimals; age as in `contacts`), then `<n> heard without a position` if any (nodes heard since connecting that share no position, within the filter) |
| `room left` | room left in the open chat's message box: `<n> bytes left` (`1 byte left`), or `<n> bytes too many` (`1 byte too many`) |
| `draft` | the open chat's message box, without trailing spaces (empty = nothing) |
| `reactions <contact>` / `reactions public channel` / `reactions channel <name>` | each message as `> <text>` (mine) or `< <sender>: <text>`, without status, followed by its reactions: `  <emoji> <names>` groups joined by ` · ` (names joined by `, `), in order of arrival (`me` = mine); reaction notes as in `chat` |
| `mention suggestions` | names for the `@…` being typed: people who wrote in the open chat (most recent first), then contacts (by name) |
| `mentions of me <contact>` / `public channel` / `channel <name>` | `<sender>: <text>` for messages mentioning my radio's name as `@[name]` |
| `radio settings` | `<setting>  <value>  [ok \| suggest …: <why> \| note: …]`: frequency, bandwidth, spreading factor, coding rate, transmit power, airtime limit, path hash size, auto-add contacts, contacts, location sharing, default region, battery |
| `radio setting <setting>` | that one line of `radio settings` |
| `region check <name>` | `<name>  <n> of <m> region-scoped packets heard match` |
| `link offer` | what the last opened link would add: `join channel  <name>` or `add contact  <name>  <type>`, then `warning  <why>` lines; or why it cannot: one line |
| `channel link <name>` | the `meshcore://channel/add` link that shares that channel |
| `settings message` | why the last change was not applied, if it was not |
| `error` | the error shown to the user, if any (empty = none) |
| `advert status` | `<zero-hop\|flood> advert sent  <result>`: `listening for repeats…`, `repeated by <names>  <n> cop(y/ies) heard, farthest <n> hop(s)`, `no repeat heard here` (after 1 min), or for zero-hop `not repeated by design: use Discover to see who hears you`; empty again 1 min after a zero-hop advert, 10 min after a flood advert |
| `capabilities` | `all features available`, or `<features>  needs firmware <release> or later` per group the radio lacks |
| `frame log` | the app's raw frame log since the last `WHEN`: `<app→radio \| radio→app>  <hex>  <meaning>`, `meaning` in the vocabulary of `codec/frames.md`. On screen only, never written to disk. |

Ages: `just now` (under 1 min), `<n> min ago`, `<n> h ago`, `<n> days ago` (rounded down).

## Two runners, same data
- **Fast runner (in-process)**: uses the digital twin (`MockTransport` + `RadioTwin`), runs on every change and in CI. Runs **all** scenarios.
- **Hardware runner**: uses `BLETransport` against the real Heltec V4. Runs only scenarios with `TAGS hardware`; `GIVEN radio` state cannot be imposed, so these scenarios use `*` for uncontrollable values, and the name `MeshCore-Base` is replaced with the real radio's name (env var `MESHMAC_DEVICE`). I run it manually before closing a version.

## Oracle
The truth about bytes is the official spec (https://docs.meshcore.io/companion_protocol/) plus the firmware source
of the version running on the radio, **confirmed live on the real radio**:
- Every frame layout in the codec cites its source (spec section or firmware file/line).
- `verify` (listen only) decodes every frame the radio sends and records only a verdict per frame
  (time, frame type, length, decoded OK/failed), never the frame contents. A layout counts as confirmed
  once a real frame of that type has decoded correctly.
- Outgoing commands are checked by `verify-send`: (1) the radio accepts them, (2) its packet counters show exactly
  one packet of the expected kind left the antenna, (3) for flood packets, the echo from a repeater matches what we sent.
- Test data (codec table rows, twin replies) is **fictional** (e.g. `MeshCore-Base`, Giulia, Rocca), built with the
  confirmed layouts. This way the twin cannot "invent" the protocol, and no real data is needed.

Privacy and airtime:
- **Nothing about other nodes is ever stored** (names, keys, positions, messages), nor the name and key of my own radio.
  One exception, decided 2026-12-02: chat history (direct messages with me, my own channel messages, channels I mark
  "keep history"), local only, encrypted with a Keychain key, kept 30 days, deletable; messages only.
- The mesh is shared: **no transmission without my explicit go** for that occasion, and as few as possible.
  Only scenarios that transmit a single, non-repeated packet may carry `TAGS hardware`.
