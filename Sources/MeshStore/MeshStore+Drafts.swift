import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Drafts and mentions


    public func setDraft(_ text: String, for chat: ChatID) { drafts[chat] = text }

    /// Bytes left in a chat's message box (negative = too long to send).
    public func roomLeft(in chat: ChatID) -> Int {
        let text = (drafts[chat] ?? "").trimmingCharacters(in: .whitespaces)
        return MessageLimits.room(for: text, inChannel: chat.isChannel, nodeName: device?.nodeName ?? "")
    }

    /// Puts `@[name] ` at the start of the open chat's message box (the MeshCore mention convention).
    public func reply(to name: String) {
        guard let chat = openChat else { return }
        let mention = "@[\(name)] "
        let current = drafts[chat] ?? ""
        if !current.hasPrefix(mention) { drafts[chat] = mention + current }
    }

    public func type(_ text: String) {
        guard let chat = openChat else { return }
        drafts[chat, default: ""] += text
    }

    /// The `@…` being typed at the end of the open chat's message box, if any.
    public var mentionQuery: String? {
        guard let chat = openChat, let draft = drafts[chat], let at = draft.lastIndex(of: "@") else { return nil }
        let query = draft[draft.index(after: at)...]
        guard !query.contains("["), !query.contains("]"), !query.contains(" ") else { return nil }
        return String(query)
    }

    /// Names for the `@…` being typed: people who wrote in the open chat (most recent first), then contacts.
    public var mentionSuggestions: [String] {
        guard let chat = openChat, let query = mentionQuery else { return [] }
        func matches(_ name: String) -> Bool { query.isEmpty || name.lowercased().hasPrefix(query.lowercased()) }
        var names: [String] = []
        for message in (chats[chat] ?? []).reversed() {
            if case .incoming(let sender) = message.direction, matches(sender), !names.contains(sender) { names.append(sender) }
        }
        names += contacts.map(\.name).filter { matches($0) && !names.contains($0) }.sorted()
        return Array(names.prefix(8))
    }

    /// Completes the `@…` being typed with `@[name] `.
    public func pick(_ name: String) {
        guard let chat = openChat, var draft = drafts[chat], let at = draft.lastIndex(of: "@"), mentionQuery != nil else { return }
        draft.replaceSubrange(at..., with: "@[\(name)] ")
        drafts[chat] = draft
    }

    /// Sends the open chat's message box and empties it.
    public func sendDraft() {
        guard let chat = openChat else { return }
        let text = (drafts[chat] ?? "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, roomLeft(in: chat) >= 0 else { return }  // too long: the radio would cut or refuse it
        drafts[chat] = ""
        send(text)
    }

    /// True when the message mentions my radio's name as `@[name]`.
    public func mentionsMe(_ message: ChatMessage) -> Bool {
        guard case .incoming = message.direction, let me = device?.nodeName, !me.isEmpty else { return false }
        return message.text.contains("@[\(me)]")
    }
}
