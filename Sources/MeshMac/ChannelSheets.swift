import AppKit
import MeshCoreKit
import MeshStore
import SwiftUI

/// UI state shared by the menu bar and the windows (which sheet is open).
@MainActor @Observable
final class AppUI {
    static let shared = AppUI()
    var addingChannel = false
    /// File → New Message… (⌘N): pick a companion to write to.
    var newMessage = false
}

/// File → Add Channel… (⇧⌘N) and the sidebar's Add Channel button: join a hashtag channel, join a private channel
/// with a shared key, or create a private channel. Nothing is written until the user confirms (CLAUDE.md).
struct AddChannelSheet: View {
    enum Kind: String, CaseIterable, Identifiable {
        case hashtag = "Hashtag"
        case join = "Join Private"
        case create = "New Private"
        var id: Self { self }
    }

    let store: MeshStore
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Kind = .hashtag
    @State private var name = ""
    @State private var key = ""
    @State private var confirming = false
    /// After creating a private channel: its name, to show the new key once the radio has it.
    @State private var created: String?

    var body: some View {
        if let created {
            CreatedChannelView(store: store, name: created) { dismiss() }
        } else {
            form
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add Channel").font(.headline)
            Picker("", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Form {
                TextField(kind == .hashtag ? "Name" : "Channel name", text: $name, prompt: Text(kind == .hashtag ? "#ciclismo" : "Friends"))
                if kind == .join {
                    TextField("Key", text: $key, prompt: Text("32 hexadecimal characters"))
                        .font(.body.monospaced())
                }
            }
            Text(explanation).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { confirming = true }
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || finalName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onChange(of: kind) { _, _ in key = "" }
        .confirmationDialog("Add \(finalName) to the radio?", isPresented: $confirming) {
            Button("Add Channel") { apply() }
        } message: {
            Text("The radio saves it in a free slot. Nothing is transmitted.")
        }
    }

    /// Hashtag names get their "#" if typed without one.
    private var finalName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard kind == .hashtag, !trimmed.isEmpty else { return trimmed }
        // Lowercase, as other apps do: everyone typing the name, in any case, shares the channel.
        return (trimmed.hasPrefix("#") ? trimmed : "#" + trimmed).lowercased()
    }

    private var explanation: String {
        switch kind {
        case .hashtag: "Anyone using the same name joins the same channel: the key comes from the name (lowercase)."
        case .join: "Ask the channel's owner for its key and paste it here."
        case .create: "MeshMac makes a new random key. Share it with the people you want in the channel."
        }
    }

    /// Why Add is disabled, shown inline (nil = fine).
    private var problem: String? {
        let name = finalName
        if name.isEmpty { return nil }
        if name.utf8.count > MeshStore.maxChannelNameBytes { return "Names can be at most \(MeshStore.maxChannelNameBytes) bytes." }
        if let existing = store.channels.first(where: { $0.name == name }) { return "\(name) is already in slot \(existing.index)." }
        if kind != .hashtag, name.hasPrefix("#") { return "Names starting with # are hashtag channels: choose Hashtag." }
        if kind == .join, !key.isEmpty, key.filter({ !$0.isWhitespace }).count != 32 || !key.filter({ !$0.isWhitespace }).allSatisfy(\.isHexDigit) {
            return "A channel key is 32 hexadecimal characters."
        }
        if kind == .join, key.isEmpty { return "Paste the channel's key." }
        if store.channels.count >= Int(store.channelSlotCount) { return "No free channel slot: remove a channel first." }
        return nil
    }

    private func apply() {
        switch kind {
        case .hashtag:
            store.addChannel(finalName)
            dismiss()
        case .join:
            store.addChannel(finalName, key: key)
            dismiss()
        case .create:
            store.createChannel(finalName)
            created = finalName
        }
    }
}

/// After creating a private channel: its key, to share.
private struct CreatedChannelView: View {
    let store: MeshStore
    let name: String
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("\(name) created", systemImage: "lock.fill").font(.headline)
            if let slot = store.channels.first(where: { $0.name == name })?.index, let key = store.channelKeyText(slot) {
                Text("Share this key with the people you want in the channel. Anyone with it can read the channel.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(key).font(.body.monospaced()).textSelection(.enabled)
                    Spacer()
                    Button("Copy") { ChannelActions.copy(key) }
                }
                .padding(8)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            } else if let message = store.settingsMessage ?? store.lastError {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } else {
                ProgressView("Saving on the radio…").controlSize(.small)
            }
            HStack {
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// Channel actions from the sidebar's context menu.
@MainActor
enum ChannelActions {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func confirmRemove(_ store: MeshStore, _ channel: ChannelSlot) {
        let alert = NSAlert()
        alert.messageText = "Remove \(channel.name) from the radio?"
        alert.informativeText = (channel.name.hasPrefix("#")
            ? "You can join it again any time by its name."
            : "To join it again you will need its key. Copy it first if you do not have it elsewhere.")
            + " Its messages are deleted from this Mac too."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { store.removeChannel(channel.name) }
    }
}
