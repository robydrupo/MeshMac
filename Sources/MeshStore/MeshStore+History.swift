import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: History

    /// Marks a channel "keep history": all its messages are kept on disk, not only mine.
    public func setKeepHistory(_ chat: ChatID, _ keep: Bool) {
        guard case .channel(let slot) = chat else { return }
        if keep { keptChannels.insert(slot) } else { keptChannels.remove(slot) }
        saveHistory()
    }

    /// Empties every chat, on screen and on disk.
    public func deleteAllHistory() {
        chats.removeAll()
        unread.removeAll()
        firstUnread.removeAll()
        saveHistory()
    }

    /// Empties a chat, on screen and on disk.
    public func deleteHistory(_ chat: ChatID) {
        chats[chat] = nil
        unread[chat] = nil
        firstUnread[chat] = nil
        saveHistory()
    }

    /// Kept on disk: direct messages, my channel messages, and all messages of kept channels.
    private func isKept(_ message: ChatMessage, in chat: ChatID) -> Bool {
        switch chat {
        case .contact: true
        case .channel(let slot):
            if keptChannels.contains(slot) { true } else if case .outgoing = message.direction { true } else { false }
        }
    }

    private func isExpired(_ date: Date?) -> Bool {
        guard let date else { return false }
        return now().timeIntervalSince(date) > Self.historyRetention
    }

    func saveHistory() {
        guard let history else { return }
        var stored: [HistorySnapshot.Message] = []
        for (chat, messages) in chats {
            let key: String
            switch chat {
            case .contact(let name): key = "contact:" + name
            case .channel(let slot): key = "channel:\(slot)"
            }
            for m in messages where isKept(m, in: chat) && !isExpired(m.receivedAt ?? m.sentAt) {
                var sender: String?
                var status: String?
                switch m.direction {
                case .incoming(let name): sender = name
                case .outgoing(.sent): status = "sent"
                case .outgoing(.sending): status = "not confirmed: the app closed while sending"
                case .outgoing(.unconfirmed(let reason)): status = "not confirmed: " + reason
                case .outgoing(.delivered): status = "delivered"
                case .outgoing(.notSent(let reason)): status = "not sent: " + reason
                }
                stored.append(.init(
                    chat: key, sender: sender, text: m.text, status: status, sentAt: m.sentAt, receivedAt: m.receivedAt,
                    reactions: m.reactions.isEmpty ? nil : m.reactions.map { .init(emoji: $0.emoji, sender: $0.sender) }))
            }
        }
        stored.sort { ($0.receivedAt ?? $0.sentAt ?? .distantPast) < ($1.receivedAt ?? $1.sentAt ?? .distantPast) }
        history.save(HistorySnapshot(
            messages: stored, keptChannels: keptChannels.sorted(),
            channelNames: Dictionary(uniqueKeysWithValues: chatChannelNames.map { (String($0.key), $0.value) }),
            channelRegions: Dictionary(uniqueKeysWithValues: channelRegions.map { (String($0.key), $0.value) })))
    }

    func loadHistory() {
        guard let snapshot = history?.load() else { return }
        keptChannels = Set(snapshot.keptChannels)
        for (slot, region) in snapshot.channelRegions ?? [:] {
            if let slot = UInt8(slot) { channelRegions[slot] = region }
        }
        for (slot, name) in snapshot.channelNames ?? [:] {
            if let slot = UInt8(slot) { chatChannelNames[slot] = name }
        }
        for m in snapshot.messages where !isExpired(m.receivedAt ?? m.sentAt) {
            let chat: ChatID
            if m.chat.hasPrefix("contact:") {
                chat = .contact(String(m.chat.dropFirst(8)))
            } else if let slot = UInt8(m.chat.dropFirst(8)) {
                chat = .channel(slot)
            } else { continue }
            let direction: ChatMessage.Direction
            if let sender = m.sender {
                direction = .incoming(sender: sender)
            } else if m.status == "delivered" {
                direction = .outgoing(.delivered)
            } else if let status = m.status, status.hasPrefix("not sent: ") {
                direction = .outgoing(.notSent(reason: String(status.dropFirst(10))))
            } else if let status = m.status, status.hasPrefix("not confirmed: ") {
                direction = .outgoing(.unconfirmed(reason: String(status.dropFirst(15))))
            } else {
                direction = .outgoing(.sent)
            }
            var message = ChatMessage(direction: direction, text: m.text)
            message.sentAt = m.sentAt
            message.receivedAt = m.receivedAt
            message.reactions = (m.reactions ?? []).map { Reaction(emoji: $0.emoji, sender: $0.sender) }
            if m.sender != nil { message.pendingReaction = Reactions.parse(m.text, inChannel: chat.isChannel) }
            chats[chat, default: []].append(message)
        }
        saveHistory()  // drops what expired
    }
}
