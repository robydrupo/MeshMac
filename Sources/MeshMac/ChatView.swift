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
                            MessageRow(store: store, message: message, previous: index > 0 ? messages[index - 1] : nil) { sender in
                                store.reply(to: sender)
                                focused = true
                            }
                            .id(index)
                        }
                    }
                    .padding(12)
                }
                // Start at the newest message, and follow new ones.
                .defaultScrollAnchor(.bottom)
                .onAppear { scrollToEnd(proxy, animated: false) }
                .onChange(of: messages.count) { _, _ in scrollToEnd(proxy, animated: true) }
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
                Button("Send") { store.sendDraft() }
                    .disabled((store.drafts[chat] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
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
        let last = messages.count - 1
        // After layout, so the lazy stack knows the last row.
        DispatchQueue.main.async {
            if animated { withAnimation { proxy.scrollTo(last, anchor: .bottom) } } else { proxy.scrollTo(last, anchor: .bottom) }
        }
    }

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
                if !grouped || hovering {
                HStack(spacing: 6) {
                    Text(sender).font(.callout.weight(.semibold)).foregroundStyle(colour)
                        .opacity(grouped ? 0.6 : 1)
                    if hovering {
                        Button { onReply(sender) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                            .buttonStyle(.borderless).font(.caption).labelStyle(.iconOnly)
                            .help("Reply to \(sender) (@[\(sender)])")
                    }
                }
                }
                Text(message.text)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(store.mentionsMe(message) ? Color.yellow.opacity(0.35) : colour.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        if store.mentionsMe(message) { RoundedRectangle(cornerRadius: 12).stroke(.orange, lineWidth: 1.5) }
                    }
                    .contextMenu { Button("Reply to \(sender)") { onReply(sender) } }
                HStack(spacing: 6) {
                    if let time = timeText { Text(time) }
                    if let details = store.detailsText(of: message) {
                        if let path = store.pathView(of: message) {
                            Button { showPath = true } label: {
                                Text(details).underline()
                            }
                            .buttonStyle(.plain)
                            .help("Show the path on a map")
                            .popover(isPresented: $showPath) { PathPanel(view: path) }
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
                Text(message.text)
                    .textSelection(.enabled)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
                // "no repeat heard" appears after a minute: re-evaluate every 5 s.
                TimelineView(.periodic(from: .now, by: 5)) { timeline in
                    let repeats = store.repeatStatus(of: message, at: timeline.date)
                    HStack(spacing: 4) {
                        if case .repeatedBy = repeats {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        if let time = timeText { Text(time) }
                        Text(statusText(status, repeats))
                    }
                    .font(.caption2)
                    .foregroundStyle(status.isFailure ? .red : .secondary)
                    .help(repeats == .noneHeard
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

    private func statusText(_ status: DeliveryStatus, _ repeats: RepeatStatus?) -> String {
        switch status {
        case .sent:
            switch repeats {
            case nil: "sent"
            case .waiting: "sent · listening for repeats…"
            case .noneHeard: "sent · no repeat heard here"
            case .repeatedBy(let labels): "sent · repeated by \(labels.joined(separator: ", "))"
            }
        case .delivered: "delivered"
        case .notSent(let reason): "not sent: \(reason)"
        }
    }
}

extension DeliveryStatus {
    var isFailure: Bool { if case .notSent = self { true } else { false } }
}
