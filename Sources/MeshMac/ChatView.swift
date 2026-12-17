import MeshCoreKit
import MeshStore
import SwiftUI

struct ChatView: View {
    let store: MeshStore
    let chat: ChatID
    @FocusState private var focused: Bool
    @State private var selectedSuggestion = 0
    @State private var showDetails = false
    @State private var confirmDelete = false
    @State private var confirmDeleteAll = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(messages.enumerated()), id: \.offset) { index, message in
                            if message.id == mark?.firstMessage { NewMessagesDivider() }
                            MessageRow(store: store, message: message, previous: index > 0 ? messages[index - 1] : nil) { sender in
                                store.reply(to: sender)
                                focused = true
                            }
                            .id(index)
                        }
                        // On screen = I am at the newest messages: what arrives is seen, and followed.
                        Color.clear.frame(height: 1)
                            .id(Self.end)
                            .onAppear { store.setAtLatest(true, in: chat) }
                            .onDisappear { store.setAtLatest(false, in: chat) }
                    }
                    .padding(12)
                }
                // Start at the first new message (after store.open), else at the newest.
                .defaultScrollAnchor(.bottom)
                .onAppear {
                    DispatchQueue.main.async {
                        if let mark, let index = messages.firstIndex(where: { $0.id == mark.firstMessage }) {
                            // The bottom marker reports whether the newest message is still on screen.
                            proxy.scrollTo(index, anchor: .top)
                        } else {
                            scrollToEnd(proxy, animated: false)
                        }
                    }
                }
                // Follow new messages only while at the newest (a message counted unread was not seen), and my own.
                .onChange(of: messages.count) { _, _ in
                    let mine = if case .outgoing = messages.last?.direction { true } else { false }
                    if mine || store.unread[chat] == nil { scrollToEnd(proxy, animated: true) }
                }
                // The last message grows (its status line, reactions, a repeat heard): stay at the bottom if I was there.
                .onChange(of: messages.last) { old, new in
                    if old?.id == new?.id, store.atLatest { scrollToEnd(proxy, animated: false) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if store.openChat == chat, !store.atLatest {
                        let count = store.unread[chat] ?? 0
                        Button { scrollToEnd(proxy, animated: true) } label: {
                            Label(count > 0 ? "\(count) new" : "Latest", systemImage: "arrow.down")
                        }
                        .buttonStyle(.borderedProminent)
                        .clipShape(Capsule())
                        .padding(12)
                        .help("Jump to the newest message")
                    }
                }
            }
            Divider()
            if !suggestions.isEmpty {
                // @-mention autocomplete: ↑↓ to choose, Return or click to insert.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(suggestions.enumerated()), id: \.offset) { index, name in
                        Text("@" + name)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(index == selectedSuggestion ? Color.accentColor.opacity(0.25) : .clear)
                            .contentShape(Rectangle())
                            .onTapGesture { store.pick(name) }
                    }
                }
                .padding(.vertical, 4)
                .background(.bar)
            }
            HStack {
                TextField(placeholder, text: draft)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit(submit)
                    .onKeyPress(.upArrow) { moveSelection(-1) }
                    .onKeyPress(.downArrow) { moveSelection(1) }
                    .onChange(of: suggestions) { _, _ in selectedSuggestion = 0 }
                // Room left: shown when it gets tight (under 40 bytes), red when too long.
                let room = store.roomLeft(in: chat)
                if room < 40 {
                    Text(room >= 0 ? "\(room)" : "−\(-room)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(room < 0 ? .red : .secondary)
                        .help(room < 0
                            ? "\(-room) byte\(room == -1 ? "" : "s") too many: messages carry at most \(MessageLimits.maxTextBytes) bytes\(chat.isChannel ? ", your name included" : "") (accented letters take 2, emoji 4)"
                            : "\(room) byte\(room == 1 ? "" : "s") left")
                }
                Button("Send") { store.sendDraft() }
                    .disabled((store.drafts[chat] ?? "").trimmingCharacters(in: .whitespaces).isEmpty || room < 0)
            }
            .padding(10)
        }
        .navigationTitle(title)
        .navigationSubtitle(store.connection.text)
        .toolbar {
            ToolbarItem {
                Menu {
                    if case .channel(let slot) = chat {
                        Toggle("Keep history of this channel", isOn: Binding(
                            get: { store.keptChannels.contains(slot) }, set: { store.setKeepHistory(chat, $0) }))
                    }
                    Button("Delete history of this chat…", role: .destructive) { confirmDelete = true }
                    Button("Delete all history…", role: .destructive) { confirmDeleteAll = true }
                } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                .help(historyHelp)
            }
            if case .contact(let name) = chat, let contact = store.contacts.first(where: { $0.name == name }) {
                ToolbarItem {
                    Button { showDetails.toggle() } label: { Label("Details", systemImage: "info.circle") }
                        .help("What is known about \(name)")
                        .popover(isPresented: $showDetails) {
                            NodeDetailView(store: store, contact: contact).frame(width: 380, height: 460)
                        }
                }
            }
        }
        .confirmationDialog("Delete this chat's history?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { store.deleteHistory(chat) }
        }
        .confirmationDialog("Delete all chat history?", isPresented: $confirmDeleteAll) {
            Button("Delete all", role: .destructive) { store.deleteAllHistory() }
        }
        .onAppear {
            store.open(chat)
            focused = true
        }
    }

    private var messages: [ChatMessage] { store.chats[chat] ?? [] }

    /// This chat's "new messages" mark, if it has one.
    private var mark: NewMessagesMark? { store.newMessages.flatMap { $0.chat == chat ? $0 : nil } }

    private var historyHelp: String {
        switch chat {
        case .contact: "Direct messages are kept for 30 days (encrypted, on this Mac only)"
        case .channel(let slot) where store.keptChannels.contains(slot): "All messages of this channel are kept for 30 days"
        case .channel: "Only your own messages are kept (30 days). Turn on “Keep history” to keep everyone's."
        }
    }

    private var title: String {
        switch chat {
        case .channel(let index): channelName(index)
        case .contact(let name): name
        }
    }

    private var placeholder: String {
        switch chat {
        case .channel(0): "Message \(channelName(0)) (everyone in range will see it)"
        case .channel(let index): "Message \(channelName(index)) (everyone with this channel will see it)"
        case .contact(let name): "Message \(name)"
        }
    }

    private func channelName(_ index: UInt8) -> String {
        store.channels.first { $0.index == index }?.name ?? "Channel \(index)"
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !messages.isEmpty else { return }
        // To the bottom marker, below the last row's padding, so it is on screen and "at the latest" holds.
        // After layout, so the lazy stack knows the last row.
        DispatchQueue.main.async {
            if animated { withAnimation { proxy.scrollTo(Self.end, anchor: .bottom) } } else { proxy.scrollTo(Self.end, anchor: .bottom) }
        }
    }

    /// The id of the 1-point marker under the last message.
    private static let end = "end"

    private var draft: Binding<String> {
        Binding(get: { store.drafts[chat] ?? "" }, set: { store.setDraft($0, for: chat) })
    }

    private var suggestions: [String] { store.openChat == chat ? store.mentionSuggestions : [] }

    /// Return inserts the highlighted suggestion while choosing a mention, otherwise sends.
    private func submit() {
        if suggestions.indices.contains(selectedSuggestion) {
            store.pick(suggestions[selectedSuggestion])
        } else {
            store.sendDraft()
        }
        focused = true
    }

    private func moveSelection(_ delta: Int) -> KeyPress.Result {
        guard !suggestions.isEmpty else { return .ignored }
        selectedSuggestion = (selectedSuggestion + delta + suggestions.count) % suggestions.count
        return .handled
    }
}

struct MessageRow: View {
    let store: MeshStore
    let message: ChatMessage
    /// The message before, to group consecutive messages from the same sender.
    var previous: ChatMessage? = nil
    var onReply: (String) -> Void = { _ in }
    @State private var hovering = false
    @State private var showPath = false

    var body: some View {
        if let parsed = message.pendingReaction, case .incoming(let sender) = message.direction {
            // A reaction whose message is not here (yet): a quiet note, not a bubble.
            Label("\(sender) reacted \(parsed.emoji) to \(parsed.to.map { "a message from \($0)" } ?? "a message") that is not here",
                  systemImage: "face.smiling")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.leading, 38).padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            bubble
        }
    }

    /// Quick reactions offered in the menus (any single emoji works on air).
    static let quickReactions = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    @ViewBuilder private func reactMenu(_ sender: String) -> some View {
        Menu("React") {
            ForEach(Self.quickReactions, id: \.self) { emoji in
                Button(emoji) { store.react(to: sender, text: message.text, emoji: emoji) }
            }
        }
    }

    @ViewBuilder private var bubble: some View {
        switch message.direction {
        case .incoming(let sender):
            let grouped = ChatPresentation.continues(message, after: previous)
            let colour = Self.palette[ChatPresentation.colorIndex(for: sender)]
            HStack(alignment: .top, spacing: 8) {
                // Avatar once per group; an empty slot keeps grouped bubbles aligned.
                if grouped {
                    Color.clear.frame(width: 30, height: 1)
                } else {
                    Text(ChatPresentation.initials(for: sender))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(colour.gradient, in: Circle())
                        .help(sender)
                }
            VStack(alignment: .leading, spacing: 2) {
                if !grouped {
                    Text(sender).font(.callout.weight(.semibold)).foregroundStyle(colour)
                }
                // Actions beside the bubble, hidden but always laid out, so hovering moves nothing.
                HStack(alignment: .center, spacing: 6) {
                    Text(MessageLinks.text(message.text))
                        .textSelection(.enabled)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(store.mentionsMe(message) ? Color.yellow.opacity(0.35) : colour.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            if store.mentionsMe(message) { RoundedRectangle(cornerRadius: 12).stroke(.orange, lineWidth: 1.5) }
                        }
                        .contextMenu {
                            Button("Reply to \(sender)") { onReply(sender) }
                            reactMenu(sender)
                        }
                    HStack(spacing: 6) {
                        Button { onReply(sender) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                            .buttonStyle(.borderless).font(.caption).labelStyle(.iconOnly)
                            .help("Reply to \(sender) (@[\(sender)])")
                        Menu {
                            ForEach(Self.quickReactions, id: \.self) { emoji in
                                Button(emoji) { store.react(to: sender, text: message.text, emoji: emoji) }
                            }
                        } label: { Image(systemName: "face.smiling") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .font(.caption)
                            .help("React (sends a short message everyone in this chat receives)")
                    }
                    .opacity(hovering ? 1 : 0)
                    .allowsHitTesting(hovering)
                }
                ReactionChips(reactions: message.reactions)
                HStack(spacing: 6) {
                    if let time = timeText { Text(time) }
                    if let details = store.detailsText(of: message) {
                        if store.pathView(of: message) != nil || !store.copyGroups(of: message).isEmpty {
                            Button { showPath = true } label: {
                                Text(details).underline()
                            }
                            .buttonStyle(.plain)
                            .help("Show every copy heard and its path on a map")
                            .popover(isPresented: $showPath) { MessageCopiesPanel(store: store, message: message) }
                        } else if message.details?.hops == nil {
                            Text(details)
                                .help("It came through repeaters, over the route the sender saved for you. Each repeater removes itself as it passes the message on, so the number of hops and the path can't be known.")
                        } else {
                            Text(details)
                        }
                    }
                }
                .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                .help(message.receivedAt.map { "Received at \($0.formatted(date: .abbreviated, time: .standard))" } ?? "")
            }
            }
            .padding(.top, grouped ? -2 : 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onHover { hovering = $0 }
        case .outgoing(let status):
            VStack(alignment: .trailing, spacing: 2) {
                Text(MessageLinks.text(message.text))
                    .textSelection(.enabled)
                    .foregroundStyle(.white)
                    .tint(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
                    .contextMenu {
                        reactMenu("me")
                        if store.canResend(message) {
                            Button("Resend") { store.resend(message.id) }
                                .help("Send the same message again. If the first one arrived, the other app may get it twice.")
                        }
                    }
                ReactionChips(reactions: message.reactions)
                // "no repeat heard" and "not confirmed" appear after a while: re-evaluate every 5 s.
                TimelineView(.periodic(from: .now, by: 5)) { timeline in
                    let repeats = store.repeatStatus(of: message, at: timeline.date)
                    let missing = store.notConfirmed(message, at: timeline.date)
                    HStack(spacing: 4) {
                        if case .repeatedBy = repeats {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        if let time = timeText { Text(time) }
                        Text(missing.map(notConfirmedText) ?? statusText(status, repeats))
                    }
                    .font(.caption2)
                    .foregroundStyle(status.isFailure ? .red : .secondary)
                    .help(missing != nil
                        ? "No delivery confirmation came back in time. The message may still have arrived: the confirmation can be lost on the way back, and a late one still turns this to delivered. A reply is not proof: it may be about something else."
                        : repeats == .noneHeard
                        ? "Your radio heard no copy of this message. Repeaters may still have passed it on: their copies may just not reach you."
                        : "")
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// When it was sent (the sender's clock for received messages).
    private var timeText: String? {
        message.sentAt.map { MessageTime.text($0, now: Date()) }
    }

    /// Sender colours: system colours, readable in light and dark mode.
    static let palette: [Color] = [.teal, .purple, .orange, .pink, .green, .indigo, .brown, .cyan]

    private func notConfirmedText(_ missing: NotConfirmed) -> String {
        "sent" + (message.attempts > 1 ? " · attempt \(message.attempts)" : "") + " · not confirmed" + (missing.repliedAfter.map { " · \($0) replied after it" } ?? "")
    }

    private func statusText(_ status: DeliveryStatus, _ repeats: RepeatStatus?) -> String {
        switch status {
        case .sent:
            switch repeats {
            case nil: message.attempts > 1 ? "sent · attempt \(message.attempts)" : "sent"
            case .waiting: "sent · listening for repeats…"
            case .noneHeard: "sent · no repeat heard here"
            case .repeatedBy(let labels): "sent · repeated by \(labels.joined(separator: ", "))"
            }
        case .delivered: "delivered"
        case .notSent(let reason): "not sent: \(reason)"
        case .sending: "sending…"
        case .unconfirmed(let reason):
            if case .repeatedBy(let labels) = repeats {
                "repeated by \(labels.joined(separator: ", ")) · not confirmed by my radio"
            } else {
                "not confirmed: \(reason)"
            }
        }
    }
}

/// Reactions under a bubble: one pill per emoji with its count; hover shows who.
struct ReactionChips: View {
    let reactions: [Reaction]

    var body: some View {
        if !reactions.isEmpty {
            HStack(spacing: 4) {
                ForEach(groups, id: \.emoji) { group in
                    HStack(spacing: 2) {
                        Text(group.emoji)
                        if group.names.count > 1 { Text("\(group.names.count)").monospacedDigit() }
                    }
                    .font(.caption)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                    .overlay { if group.names.contains("you") { Capsule().stroke(Color.accentColor, lineWidth: 1) } }
                    .help(group.names.joined(separator: ", "))
                }
            }
        }
    }

    private var groups: [(emoji: String, names: [String])] {
        var result: [(emoji: String, names: [String])] = []
        for reaction in reactions {
            let name = reaction.sender ?? "you"
            if let index = result.firstIndex(where: { $0.emoji == reaction.emoji }) {
                result[index].names.append(name)
            } else {
                result.append((reaction.emoji, [name]))
            }
        }
        return result
    }
}

extension DeliveryStatus {
    var isFailure: Bool { if case .notSent = self { true } else { false } }
}

/// The line above the first message I had not seen when I opened the chat.
private struct NewMessagesDivider: View {
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.red.opacity(0.6)).frame(height: 1)
            Text("New messages").font(.caption.bold()).foregroundStyle(.red)
            Rectangle().fill(.red.opacity(0.6)).frame(height: 1)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
