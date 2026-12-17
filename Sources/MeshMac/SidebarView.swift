import MeshCoreKit
import MeshStore
import SwiftUI

struct SidebarView: View {
    let store: MeshStore
    @Binding var selection: ChatID?
    @State private var contactFilter = ""
    @State private var contactType: ContactType?
    @State private var qrChannel: ChannelSlot?
    @State private var regionChannel: ChannelSlot?

    var body: some View {
        // The list fills the column; the connection header is pinned above it (the list makes room for it,
        // whatever its height), the standard way to put a header over a scrolling list.
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
            List(selection: $selection) {
                Section("Channels") {
                    if store.channels.isEmpty {
                        Label("Public", systemImage: "number")
                            .badge(store.unread[.publicChannel] ?? 0)
                            .tag(ChatID.publicChannel)
                    }
                    ForEach(store.channels) { channel in
                        Label(channel.name + (store.keptChannels.contains(channel.index) ? " ⏱" : "")
                              + (store.channelRegions[channel.index].map { " · #\($0)" } ?? ""),
                              systemImage: channel.index == 0 ? "globe" : channel.name.hasPrefix("#") ? "number" : "lock")
                            .badge(store.unread[.channel(channel.index)] ?? 0)
                            .tag(ChatID.channel(channel.index))
                            .contextMenu {
                                if channel.index != 0, !channel.name.hasPrefix("#"), let key = store.channelKeyText(channel.index) {
                                    Button("Copy Channel Key") { ChannelActions.copy(key) }
                                        .help("Share it with people you want in this channel")
                                }
                                if channel.name.hasPrefix("#") {
                                    Button("Copy Channel Name") { ChannelActions.copy(channel.name) }
                                }
                                if channel.index != 0, let link = store.channelLink(channel.name) {
                                    Button("Copy Channel Link") { ChannelActions.copy(link) }
                                        .help("A meshcore:// link: MeshMac and the MeshCore app join the channel from it")
                                    Button("Show QR Code…") { qrChannel = channel }
                                }
                                Divider()
                                Button(store.channelRegions[channel.index].map { "Channel Region: #\($0)…" } ?? "Channel Region…") {
                                    regionChannel = channel
                                }
                                .disabled(!store.capabilities.supports(.defaultRegion))
                                .help(store.capabilities.supports(.defaultRegion)
                                      ? "The region your messages in this channel go out with; everything else keeps your radio's default region"
                                      : MeshStore.channelRegionNeedsFirmware)
                                if channel.index != 0 {
                                    Divider()
                                    Button("Remove Channel…", role: .destructive) { ChannelActions.confirmRemove(store, channel) }
                                }
                            }
                    }
                }
                Section("Direct Messages") {
                    ForEach(store.directConversations, id: \.self) { name in
                        DirectMessageRow(name: name, last: store.chats[.contact(name)]?.last, now: store.now())  // the timeline redraws it
                            .badge(store.unread[.contact(name)] ?? 0)
                            .tag(ChatID.contact(name))
                            .contextMenu {
                                Button("Close Conversation") {
                                    if selection == .contact(name) { selection = nil }
                                    store.closeConversation(name)
                                }
                                .help("Hide it until the next message; the history stays")
                            }
                    }
                    Button { AppUI.shared.newMessage = true } label: {
                        Label("New Message…", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .selectionDisabled()
                    .help("Write to a companion (⌘N)")
                }
                Section("Contacts") {
                    // Filters as the first rows (not in the header), so the collapse arrow sits next to "Contacts"
                    // and collapsing hides them too.
                    if store.contactsFull {
                        // The radio's CONTACTS_FULL: new nodes are heard but not kept.
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Contact list full: new nodes are not being added", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                            SettingsLink { Text("Replace the oldest when full…") }
                                .buttonStyle(.link)
                        }
                        .font(.caption)
                        .selectionDisabled()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("Filter by name", text: $contactFilter)
                            .textFieldStyle(.roundedBorder)
                        Picker("Type", selection: $contactType) {
                            Text("All types (\(store.contacts.count))").tag(ContactType?.none)
                            ForEach(store.contactTypeCounts, id: \.type) { item in
                                Text("\(Self.typeName(item.type)) (\(item.count))").tag(ContactType?.some(item.type))
                            }
                        }
                        .labelsHidden()
                    }
                    .padding(.vertical, 2)
                    .selectionDisabled()
                    ForEach(store.contacts(matching: contactFilter, type: contactType), id: \.publicKey) { contact in
                        ContactRow(contact: contact, lastHeard: store.lastHeardAge(of: contact, at: timeline.date))
                            .tag(ChatID.contact(contact.name))
                    }
                    if store.contacts(matching: contactFilter, type: contactType).isEmpty, !store.contacts.isEmpty {
                        Text("No contacts match").foregroundStyle(.secondary).selectionDisabled()
                    }
                }
                Section("Neighbours") {
                    ForEach(store.neighbours.sorted { ($0.lastAdvertSNR ?? -99) > ($1.lastAdvertSNR ?? -99) }, id: \.publicKey) { contact in
                        // Same destination as in Contacts: details for repeaters and rooms, chat for companions.
                        HStack {
                            Image(systemName: contact.type == .repeater ? "antenna.radiowaves.left.and.right"
                                  : contact.type == .room ? "person.3" : "person")
                                .foregroundStyle(.secondary).frame(width: 18)
                            Text(contact.name).lineLimit(1)
                            Spacer()
                            if let snr = contact.lastAdvertSNR {
                                Text("SNR \(snr, specifier: "%.1f")").foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .tag(ChatID.contact(contact.name))
                    }
                }
            }
            .listStyle(.sidebar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // Like Reminders' "Add List": the way to add to the sidebar.
                HStack {
                    Button { AppUI.shared.addingChannel = true } label: {
                        Label("Add Channel", systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!store.connection.isConnected)
                    .help("Join a hashtag or private channel, or create one (⇧⌘N)")
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    ConnectionPanel(store: store)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                }
            }
            .sheet(item: $regionChannel) { channel in ChannelRegionSheet(store: store, channel: channel) }
            .sheet(item: $qrChannel) { channel in
                if let link = store.channelLink(channel.name) { ChannelQRSheet(name: channel.name, link: link) }
            }
    }
}

extension SidebarView {
    static func typeName(_ type: ContactType) -> String {
        switch type {
        case .companion: "Companions"
        case .repeater: "Repeaters"
        case .room: "Room servers"
        case .sensor: "Sensors"
        case .unknown: "Other"
        }
    }
}

/// A conversation in Direct Messages: the name, and when its last message was sent or received.
struct DirectMessageRow: View {
    let name: String
    let last: ChatMessage?
    let now: Date

    var body: some View {
        HStack {
            Image(systemName: "person").foregroundStyle(.secondary).frame(width: 18)
            Text(name).lineLimit(1)
            Spacer()
            if let at = last.flatMap({ $0.receivedAt ?? $0.sentAt }) {
                Text(Age.text(seconds: max(0, Int(now.timeIntervalSince(at)))))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// File → New Message… (⌘N): pick a companion; its chat opens and the conversation joins Direct Messages.
struct NewMessageSheet: View {
    let store: MeshStore
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""

    private var companions: [Contact] {
        store.contacts(matching: filter, type: .companion).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Message").font(.headline)
            TextField("Search companions", text: $filter)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if let first = companions.first { pick(first.name) } }
            List(companions, id: \.publicKey) { contact in
                Button { pick(contact.name) } label: {
                    HStack {
                        Text(contact.name)
                        Spacer()
                        Text(contact.routeHops.map { $0 == 0 ? "direct" : "\($0) hop\($0 == 1 ? "" : "s")" } ?? "no route")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 240)
            .overlay { if companions.isEmpty { Text("No companions").foregroundStyle(.secondary) } }
            HStack { Spacer(); Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding()
        .frame(width: 360)
    }

    private func pick(_ name: String) {
        open(name)
        dismiss()
    }
}

struct ContactRow: View {
    let contact: Contact
    /// Seconds since the radio last heard it.
    let lastHeard: Int?

    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(contact.name).lineLimit(1)
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(contact.routeHops.map { $0 == 0 ? "direct" : "\($0) hop\($0 == 1 ? "" : "s")" } ?? "no route")
                if let lastHeard {
                    Text("heard \(Age.text(seconds: lastHeard))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var icon: String {
        switch contact.type {
        case .companion: "person"
        case .repeater: "antenna.radiowaves.left.and.right"
        case .room: "person.3"
        case .sensor: "sensor"
        case .unknown: "questionmark.circle"
        }
    }
}

/// What the radio has been hearing: packets in the last 10 min, the last one's SNR, and warnings.
struct ReceptionView: View {
    let store: MeshStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            let reception = store.reception(at: timeline.date)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.secondary)
                    Text("Heard \(reception.recentPackets) packet\(reception.recentPackets == 1 ? "" : "s") in \(Int(Reception.window / 60)) min")
                    if let last = reception.lastPacket {
                        Text("· last \(Age.text(seconds: last.secondsAgo)) · SNR \(last.snr, specifier: "%.1f")")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                ForEach(reception.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// Compact connection status at the top of the sidebar: radio, state, battery, reception; actions in a ⋯ menu.
/// (Adverts are in the toolbar and the Radio menu; settings in MeshMac → Settings…, ⌘,.)
struct ConnectionPanel: View {
    let store: MeshStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.title3)
                    .foregroundStyle(store.connection.isConnected ? Color.accentColor : .secondary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(radioName).font(.headline).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(color).frame(width: 7, height: 7)
                        Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                if store.connection != .disconnected {
                    Menu {
                        SettingsLink { Text("Radio Settings…") }
                        Button("Signal Window") { openWindow(id: "signal") }
                        Divider()
                        Button("Disconnect") { store.disconnect() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Radio actions")
                }
            }
            if store.connection.isConnected {
                ReceptionView(store: store)
                AdvertStatusView(store: store)
            }
            if store.connection == .disconnected {
                HStack {
                    Button("Scan for radios") { store.scan() }.controlSize(.small)
                    Spacer()
                }
                ForEach(store.devices.sorted(), id: \.self) { name in
                    HStack {
                        Text(name).font(.callout)
                        Spacer()
                        Button("Connect") { store.connect(to: name) }.controlSize(.small)
                    }
                }
            }
            if let error = store.lastError {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(2)
            }
        }
    }

    private var radioName: String {
        switch store.connection {
        case .connected(let name), .connecting(let name), .reconnecting(let name): store.device?.nodeName ?? name
        case .disconnected: "No radio"
        }
    }

    private var statusText: String {
        var parts: [String]
        switch store.connection {
        case .connected: parts = ["Connected"]
        case .connecting: parts = ["Connecting…"]
        case .reconnecting: parts = ["Reconnecting…"]
        case .disconnected: parts = ["Disconnected"]
        }
        if store.connection.isConnected, let mv = store.settingsReport?.batteryMillivolts {
            parts.append(String(format: "%.2f V", Double(mv) / 1000))
        }
        return parts.joined(separator: " · ")
    }

    private var color: Color {
        switch store.connection {
        case .connected: .green
        case .connecting, .reconnecting: .orange
        case .disconnected: .secondary
        }
    }
}

/// The last advert I sent and who repeated it (flood), or why it cannot be confirmed (zero-hop).
struct AdvertStatusView: View {
    let store: MeshStore

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { timeline in
            if let status = store.advertStatus(at: timeline.date) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "megaphone").foregroundStyle(.secondary)
                    Text("\(status.mode == .flood ? "Flood" : "Zero-hop") advert \(status.sentAt.formatted(date: .omitted, time: .shortened)) · "
                         + status.result.replacingOccurrences(of: "  ", with: " · "))
                        .foregroundStyle(status.result.hasPrefix("repeated") ? .green : .secondary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption)
            }
        }
    }
}
