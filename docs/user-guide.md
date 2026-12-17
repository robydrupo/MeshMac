# MeshMac user guide

Short answers to "how do I…?". Each section stands on its own: jump to what you need.

**No radio yet?** Start MeshMac with `--demo` (e.g. `open -n /Applications/MeshMac.app --args --demo`): an
invented mesh to click around in. Nothing is sent or saved.

---

## 1. Get started

1. Build and install: `scripts/make-app.sh --install` (see the [README](../README.md#build-and-run)).
2. **Disconnect the phone app** from the radio. The radio accepts one Bluetooth client at a time.
3. Open MeshMac → **Scan for radios** → **Connect**.
4. The first time, macOS asks for Bluetooth permission and the radio's **PIN** (default `123456`, or the one on its
   screen).

MeshMac reconnects to the same radio by itself next time, and after a Bluetooth drop (it retries every 10 s).

---

## 2. The window

| Where | What |
|---|---|
| **Sidebar** | Your radio (top), **Channels**, **Direct Messages** (people you're talking to, newest first), **Contacts** (every node), **Neighbours** (heard directly), **Add Channel** (bottom). |
| **Middle** | The chat you picked. For a repeater or room server: its details instead. |
| **Toolbar** | **Advert**, **Signal**, **Map**, **Packets and frames**. |

---

## 3. Chat

| To… | Do this |
|---|---|
| Send | Type, press **Return**. |
| Write to someone | **New Message…** (⌘N) under Direct Messages, pick a companion. Or click them in **Contacts**. |
| Tidy Direct Messages | Right-click a conversation → **Close Conversation**. It comes back with the next message; the history stays. |
| Catch up on what you missed | Open the chat: it starts at the first message you hadn't seen, under a red **New messages** line. **↓ Latest** (or **↓ N new**) jumps to the newest. A message counts as unread until you see it: also in the open chat while MeshMac is in the background or minimized, or while you're scrolled up. |
| Reply | Hover a message → **Reply**. It adds `@[name]`. |
| Mention someone | Type `@` and pick a name. Messages that mention you are **yellow**. |
| React | Hover a message → 🙂 → pick an emoji. Others see it as a reaction in MeshCore apps that support it. |
| See how a message travelled | Click the grey line under it (`via … · hops · SNR`): the path, with a map. Direct messages have a path when they came by flood and your radio heard the packet (none if two possible packets were heard). **saved route** = it came through repeaters over a route the sender had saved; such messages carry no hop count or path. |
| See the route your messages to a contact follow | In the direct chat, **Details** (ⓘ in the toolbar): **route** lists the repeaters from your side; **Show on Map** draws it. `unknown` = your next message floods. The contact's replies may come back by another route, which only its radio knows. |
| See every route a channel message took | Same click: when more than one copy was heard, pick one from the menu at the top to see its path on the map (each line: hops, the last repeater before your radio, SNR; "delivered" = the copy the app received, the one you can ping). Hover a cut-off name to read it in full. Very long messages on long routes have no path: the radio does not pass packets that big on to the app. |

**Length:** messages are limited to 160 bytes (emoji count more). A counter appears near the limit; **Send** is off
when it is too long.

**Your message's status:**
- **sending** — on its way to the radio.
- **sent** — the radio transmitted it.
- **delivered** — (direct messages) the other radio confirmed it.
- **not confirmed** after **sent** — (direct messages) no confirmation came back within the radio's timeout. It may
  still have arrived: confirmations get lost too, and a late one still turns it to **delivered**. "… replied after it"
  means the contact wrote since: a hint, not proof. MeshMac never resends by itself: right-click your message →
  **Resend** to send it again (it then shows **attempt 2**, …). If the first one did arrive, the other app may show it
  twice; MeshMac shows a repeated message from a contact only once.
- **repeated by …** — (channels) these repeaters passed it on.
- **not confirmed: …** — Bluetooth dropped while sending: it may or may not have gone out.

---

## 4. Channels

| To… | Do this |
|---|---|
| Join a public topic channel | **Add Channel** (⇧⌘N) → **Hashtag** → type a name, e.g. `#hiking`. Anyone with the same name is in. |
| Join a private channel | **Add Channel** → **Join Private** → name + the 32-character key someone gave you. |
| Create a private channel | **Add Channel** → **New Private** → name. Copy the key it shows and share it. |
| Join from a link | Click a `meshcore://channel/add…` link in a message (or open one from another app) → check the name → **Join Channel**. Nothing is added until you press it. |
| Add a contact from a link | Click a `meshcore://contact/add…` link → **Add Contact**. It has no route until you hear from it. |
| Share a channel | Right-click it → **Copy Channel Link** (MeshMac and the MeshCore app join from it), **Show QR Code…** (scan it with the MeshCore app on a phone), **Copy Channel Key** (private) or **Copy Channel Name** (hashtag). |
| Give a channel its own region | Right-click it → **Channel Region…** → type the region (e.g. `#it-laz`) → **Save**. The sidebar shows it next to the name. **Remove Region** goes back to your radio's default. |
| Remove a channel | Right-click it → **Remove Channel…**. Its messages are deleted from this Mac too. |

Adding or removing a channel or a contact only changes your radio's lists: nothing is transmitted.

**Regions:** your messages travel with your radio's **default region** (Settings), unless the channel has a region of
its own: then just your messages in that channel use it. Other channels, direct messages and adverts keep the default,
and MeshMac never changes the radio's default region for a channel. What you receive does not depend on regions.
Channel regions are kept on this Mac (needs companion firmware 1.15).

A link may name a **region** (e.g. `#it-laz`). If it differs from your radio's default region, the join window
warns you; give the channel that region with **Channel Region…** after joining.

---

## 5. Your radio and the mesh

| To… | Do this |
|---|---|
| Let nearby radios know you exist | **Advert** → **Zero-hop** (⇧⌘A). Only radios that hear you directly. |
| Let the whole mesh know you exist | **Advert** → **Flood…**. Asks first: it uses everyone's airtime. |
| Check signal, noise and airtime | **Signal** (⇧⌘S). |
| Find a better spot for the radio | **Signal** → **Live** on, then move the radio. Listening only. |
| See who hears *you* | **Signal** → **Discover who hears me…** (one short transmission). |
| Read the repeaters table | **Signal** → **Repeaters heard directly**: **I hear them** = how well your radio hears each one, **They hear me** = how well it heard you (after Discover). Both are SNR in dB: higher is better. A repeater not in your contacts shows as "unknown repeater (ID …)", one row even when its ID arrives at different lengths. |
| See nodes on a map | **Map** (⇧⌘M). Icon = type, colour = how it was heard (legend bottom-left). |
| See every packet heard | **Packets and frames** → **Packets**. **Frames** = the raw Bluetooth traffic. |

---

## 6. Repeaters: ping and trace

Click a repeater in the sidebar (or on the map) to see its details.

| To… | Do this |
|---|---|
| Test the route to a repeater | **Ping…** → **Send ping**. |
| Test the route a message came through | Click the grey line under the message → **Ping This Route…**. |
| Test a route of your choice | Radio menu → **Ping a Route…** → add repeaters in order with **+** (type in **Filter by name** to find one), starting with one marked **heard directly** → **Send Ping…**. It comes back the same way. |
| Find where a ping got lost | After **No answer** → **Find the Weak Link…**. |
| Compare before and after a change | Ping again: **Recent pings** lists the last 5. |

**Reading the route drawing:**

```
 →   Me ━━━━ Rocca ━━━━ Colle        top lane: the way out
 ←   Me ━━━━ Rocca ━━━━ Colle        bottom lane: the way back
```

- **Green** = good, **orange** = getting weak, **red** = at the limit. The number is the SNR.
- **⚠** = the weakest link.
- **✕** = no answer and nobody reported this link.

**While you wait** there is no drawing: your radio only hears the ping pass repeaters in its own range, so the rest
is known only from the answer. If it hears one, the status says **reached Rocca**. With **No answer · reached Rocca,
lost after that**, the drawing shows the part that was heard.

Only repeaters and room servers pass a ping on: companions can't be pinged.

---

## 7. Settings (⌘,)

Radio, contacts, privacy and advanced settings, with suggestions from what your radio hears.
Nothing changes until you press **Apply…** and confirm. MeshMac then reads the setting back from the radio.

**Contacts:** the radio never drops a contact for going quiet. When its list is full (350 on a Heltec V4) it either
**replaces the contact heard from longest ago** (favourites stay) or **stops adding new nodes**: pick one in
**Contacts → When the list is full**. A replaced contact leaves MeshMac's list too; with "stop adding" on, the sidebar
warns *Contact list full: new nodes are not being added* until the radio adds one again.

---

## 8. History and privacy

- **Kept for 30 days**, encrypted on this Mac: direct messages and your own channel messages.
- **Other people's channel messages** stay in memory only and disappear when you quit, unless you turn on
  **History** → **Keep history of this channel** for that channel (shown with ⏱).
- **History** → **Delete history of this chat…** or **Delete all history…** to erase.
- The encryption key is in your Keychain, for this Mac only. Nodes, keys, positions and packets are never saved.

---

## 9. What sends something over the air

The mesh is shared: MeshMac transmits only when you do one of these.

| Action | Asks first? |
|---|---|
| Send a message or reaction | — |
| Resend a direct message | — |
| Zero-hop advert | — |
| Flood advert | yes |
| Discover who hears me | yes |
| Ping / Ping This Route / Ping a Route / Find the Weak Link | yes (shows how many transmissions) |

Everything else (scanning, Signal, Live, Map, Packets, channels, settings) only listens or talks to your own radio.

---

## 10. Troubleshooting

| Problem | Try |
|---|---|
| The radio isn't found | Disconnect the phone app; make sure the radio runs the **BLE companion** firmware. |
| Connection drops | Wait: MeshMac reconnects by itself, trying every 10 s. Or Radio menu → **Connect**. |
| macOS asks for your Keychain password | It protects the history key. A rebuild with a different signature makes macOS ask again: see the [README](../README.md#build-and-run). |
| A message says "not confirmed" | Check the chat on another device before sending it again. |
| Ping says "No answer" | "reached …" tells you the last repeater heard passing it on. Use **Find the Weak Link…**, or try a repeater closer to you. |
| Something else went wrong | Note the time, then run `scripts/logs.sh` (last hour) or `scripts/logs.sh 15m` in Terminal and attach the output to an issue. It lists Bluetooth events and message *types* only: never text, names, keys or positions. |

---

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘N | New Message |
| ⇧⌘N | Add Channel |
| ⇧⌘A | Send zero-hop advert |
| ⇧⌘S | Signal window |
| ⇧⌘M | Mesh Map |
| ⌘, | Settings |
