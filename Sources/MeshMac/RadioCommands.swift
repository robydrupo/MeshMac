import AppKit
import MeshCoreKit
import MeshStore
import SwiftUI

/// Actions shared by the toolbar and the Radio menu.
@MainActor
enum RadioActions {
    /// A flood advert is repeated across the whole mesh: always ask first.
    static func sendFloodAdvert(_ store: MeshStore) {
        let alert = NSAlert()
        alert.messageText = "Send a flood advert?"
        alert.informativeText = "A flood advert is repeated across the whole mesh. Use it rarely."
        alert.addButton(withTitle: "Send Flood Advert")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { store.sendAdvert(.flood) }
    }

    /// Discovery transmits one short zero-hop packet: ask first.
    static func discover(_ store: MeshStore) {
        let alert = NSAlert()
        alert.messageText = "Discover nearby repeaters?"
        alert.informativeText = "Sends one short packet, heard only by nodes in direct range. Each nearby repeater answers once."
        alert.addButton(withTitle: "Send Discovery")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { store.discoverRepeaters() }
    }
}

/// The Radio menu in the menu bar.
struct RadioCommands: Commands {
    let store: MeshStore
    @Environment(\.openWindow) private var openWindow
    @AppStorage("lastDevice", store: Demo.defaults) private var lastDevice = ""

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Message…") { AppUI.shared.newMessage = true }
                .keyboardShortcut("n", modifiers: [.command])
            Button("Add Channel…") { AppUI.shared.addingChannel = true }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!store.connection.isConnected)
        }
        CommandMenu("Radio") {
            if store.connection == .disconnected {
                Button(lastDevice.isEmpty ? "Connect" : "Connect to \(lastDevice)") { store.connect(to: lastDevice) }
                    .disabled(lastDevice.isEmpty)
            } else {
                Button("Disconnect") { store.disconnect() }
            }
            Divider()
            Button("Send Zero-hop Advert") { store.sendAdvert(.zeroHop) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(!store.connection.isConnected)
            Button("Send Flood Advert…") { RadioActions.sendFloodAdvert(store) }
                .disabled(!store.connection.isConnected)
            Button("Discover Nearby Repeaters…") { RadioActions.discover(store) }
                .disabled(!store.connection.isConnected)
            Button("Ping a Route…") { openWindow(id: "ping-route") }
            Divider()
            Button("Signal Window") { openWindow(id: "signal") }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("Mesh Map") { openWindow(id: "map") }
                .keyboardShortcut("m", modifiers: [.command, .shift])
        }
    }
}
