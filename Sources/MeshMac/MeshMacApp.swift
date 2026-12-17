import AppKit
import MeshCoreKit
import MeshStore
import SwiftUI

/// Development entry point: a SwiftPM executable with an embedded Info.plist (no sandbox yet).
/// The sandboxed Xcode app project comes later (see CLAUDE.md, v0.2).
@main
struct MeshMacApp: App {
    // Chat history: encrypted file, key in the Keychain (CLAUDE.md privacy exception).
    // Demo mode (`--demo`): the radio twin with a fictional mesh, no Bluetooth, nothing on disk.
    @State private var store = Demo.isOn ? Demo.world.store : MeshStore(
        client: MeshCoreClient(transport: BLETransport()),
        history: EncryptedFileHistoryStorage(url: EncryptedFileHistoryStorage.defaultURL()))

    var body: some Scene {
        WindowGroup(Demo.isOn ? "MeshMac — Demo" : "MeshMac") {
            ContentView(store: store)
                .frame(minWidth: 820, minHeight: 520)
                // meshcore:// links opened from other apps (Safari, Messages…).
                .onOpenURL { store.openLink($0.absoluteString) }
                .onAppear {
                    // Without an app bundle, macOS starts us as a background process.
                    NSApplication.shared.setActivationPolicy(.regular)
                    NSApplication.shared.activate()
                    Demo.start()
                }
        }
        .commands { RadioCommands(store: store) }
        // One window for the radio's surroundings (replaces the Environment popover and the Spot finder).
        Window("Signal", id: "signal") {
            SignalView(store: store)
        }
        .defaultSize(width: 600, height: 720)
        // Every node with a known position (memory only).
        Window("Mesh Map", id: "map") {
            MeshMapView(store: store)
        }
        .defaultSize(width: 900, height: 650)
        // Radio → Ping a Route…: a trace through repeaters the user picks.
        Window("Ping a Route", id: "ping-route") {
            PingRouteView(store: store)
        }
        .defaultSize(width: 620, height: 640)
        // MeshMac → Settings… (⌘,): the radio's settings.
        Settings {
            SettingsView(store: store)
        }
    }
}
