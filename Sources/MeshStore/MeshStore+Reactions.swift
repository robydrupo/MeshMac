import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Reactions

    /// A received message: a reaction goes under its target (or becomes a note until the target arrives); an ordinary
    /// message is appended and collects the reactions that were waiting for it.
    func receiveMessage(_ message: ChatMessage, in chat: ChatID) {
        guard case .incoming(let sender) = message.direction else { return }
        if let parsed = Reactions.parse(message.text, inChannel: chat.isChannel) {
            let reaction = Reaction(emoji: parsed.emoji, sender: sender)
            if let index = target(of: parsed, in: chat) {
                if !(chats[chat]?[index].reactions.contains(reaction) ?? false) { chats[chat]?[index].reactions.append(reaction) }
                saveHistory()
            } else if !(chats[chat] ?? []).contains(where: { $0.pendingReaction == parsed && $0.direction == message.direction }) {
                var note = message
                note.pendingReaction = parsed
                append(note, to: chat)
            }
            return
        }
        append(message, to: chat)
        // Reactions that arrived before this message.
        guard let messages = chats[chat], var newest = messages.last else { return }
        let code = reactionCode(of: newest), author = authorName(of: newest)
        var rest: [ChatMessage] = []
        for note in messages.dropLast() {
            if let parsed = note.pendingReaction, parsed.code == code, !chat.isChannel || parsed.to == author,
               case .incoming(let reactor) = note.direction {
                let reaction = Reaction(emoji: parsed.emoji, sender: reactor)
                if !newest.reactions.contains(reaction) { newest.reactions.append(reaction) }
            } else {
                rest.append(note)
            }
        }
        if rest.count < messages.count - 1 {
            chats[chat] = rest + [newest]
            saveHistory()
        }
    }

    /// The code reactions use for a message (its text and the sender's timestamp).
    func reactionCode(of message: ChatMessage) -> String? {
        guard message.pendingReaction == nil, let sentAt = message.sentAt else { return nil }
        return Reactions.code(text: message.text, timestamp: UInt32(clamping: Int(sentAt.timeIntervalSince1970)))
    }

    /// Who wrote a message, as channel reactions name it (my radio's name for mine).
    private func authorName(of message: ChatMessage) -> String? {
        switch message.direction {
        case .incoming(let sender): sender
        case .outgoing: device?.nodeName
        }
    }

    /// The newest message a reaction is for.
    private func target(of parsed: Reactions.Parsed, in chat: ChatID) -> Int? {
        chats[chat]?.indices.reversed().first { index in
            let message = chats[chat]![index]
            return reactionCode(of: message) == parsed.code && (!chat.isChannel || authorName(of: message) == parsed.to)
        }
    }

    /// Reacts to a message in the open chat (`sender` "me" = my own message): sends one short text message.
    public func react(to sender: String, text: String, emoji: String) {
        guard let chat = openChat, let messages = chats[chat],
              let index = messages.indices.reversed().first(where: { index in
                  let message = messages[index]
                  guard message.text == text, message.pendingReaction == nil else { return false }
                  switch message.direction {
                  case .incoming(let name): return name == sender
                  case .outgoing: return sender == "me"
                  }
              }),
              let code = reactionCode(of: messages[index])
        else { return }
        let wire = Reactions.text(emoji: emoji, to: chat.isChannel ? authorName(of: messages[index]) : nil, code: code)
        run { store in
            switch chat {
            case .contact(let name):
                guard let contact = store.contacts.first(where: { $0.name == name }) else { return }
                _ = try await store.client.sendText(to: contact.publicKey.prefix(6), text: wire)
            case .channel(let slot):
                try await store.client.sendChannelText(channel: slot, text: wire)
            }
            let mine = Reaction(emoji: emoji, sender: nil)
            if store.chats[chat]?.indices.contains(index) == true, !(store.chats[chat]![index].reactions.contains(mine)) {
                store.chats[chat]![index].reactions.append(mine)
                store.saveHistory()
            }
        }
    }

    public func clearFrameLog() {
        frameLog.removeAll()
    }

    public func sendAdvert(_ mode: AdvertMode) {
        run { store in
            try await store.client.sendSelfAdvert(mode)
            store.lastAdvert = (mode, store.now(), [])
        }
    }
}
