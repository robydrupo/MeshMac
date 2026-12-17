import AppKit
import MeshStore
import SwiftUI

struct ContentView: View {
    let store: MeshStore
    @State private var selection: ChatID? = .publicChannel
    @AppStorage("lastDevice", store: Demo.defaults) private var lastDevice = ""
    @State private var showFrameLog = false
    @State private var inspectorTab = 0
    @Environment(\.openWindow) private var openWindow

    /// MeshMac is in front and its main window (the chats) is not minimized. The other windows keep their titles.
    private static var chatsOnScreen: Bool {
        NSApp.isActive && NSApp.windows.contains {
            $0.canBecomeMain && $0.isVisible && !$0.isMiniaturized && !["Signal", "Mesh Map", "Ping a Route"].contains($0.title)
        }
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store, selection: $selection)
                .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } detail: {
            if case .contact(let name) = selection,
               let contact = store.contacts.first(where: { $0.name == name }),
               contact.type.relays {
                // Repeaters and rooms: details, not a chat.
                NodeDetailView(store: store, contact: contact)
                    .id(selection)
                    .onAppear { store.closeChat() }
            } else if let selection {
                ChatView(store: store, chat: selection)
                    .id(selection)
            } else {
                ContentUnavailableView("No chat selected", systemImage: "bubble.left.and.bubble.right")
                    .onAppear { store.closeChat() }
            }
        }
        // meshcore:// links clicked in a message: show what they would add (nothing is written yet).
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme?.lowercased() == "meshcore" else { return .systemAction }
            store.openLink(url.absoluteString)
            return .handled
        })
        .sheet(isPresented: Binding(get: { store.linkOffer != nil }, set: { if !$0 { store.dismissLink() } })) {
            if let offer = store.linkOffer { LinkOfferSheet(store: store, offer: offer) }
        }
        .inspector(isPresented: $showFrameLog) {
            Group {
                if inspectorTab == 0 { PacketsView(store: store) } else { FrameLogView(store: store) }
            }
            .frame(maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("", selection: $inspectorTab) {
                    Text("Packets").tag(0)
                    Text("Frames").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(8)
            }
            .inspectorColumnWidth(min: 320, ideal: 420, max: 700)
        }
        .toolbar {
            ToolbarItem {
                // A plain menu (not a split button): adverts transmit, so nothing is sent until a choice is made.
                Menu {
                    Section("Announce my radio") {
                        Button {
                            store.sendAdvert(.zeroHop)
                        } label: {
                            Text("Zero-hop advert")
                            Text("Only radios in direct range hear it. Light on airtime.")
                        }
                        Button {
                            RadioActions.sendFloodAdvert(store)
                        } label: {
                            Text("Flood advert…")
                            Text("Repeated across the whole mesh. Use rarely.")
                        }
                    }
                } label: {
                    Label("Advert", systemImage: "megaphone")
                        .labelStyle(.titleAndIcon)
                }
                .menuIndicator(.visible)
                .disabled(!store.connection.isConnected)
                .help("Send an advert so others can find your radio")
            }
            ToolbarItem {
                Button {
                    openWindow(id: "signal")
                } label: {
                    Label("Signal", systemImage: "dot.radiowaves.up.forward")
                }
                .help("Noise, repeaters, airtime and activity; Live mode to find a better spot (listening only)")
            }
            ToolbarItem {
                Button {
                    openWindow(id: "map")
                } label: {
                    Label("Map", systemImage: "map")
                }
                .help("Every node with a known position: icon = type, colour = how it was heard")
            }
            ToolbarItem {
                Button {
                    showFrameLog.toggle()
                } label: {
                    Label("Packets and frames", systemImage: "list.bullet.rectangle")
                }
                .help("Show every packet heard (decoded) and every frame exchanged with the radio")
            }
        }
        .sheet(isPresented: Binding(get: { AppUI.shared.addingChannel }, set: { AppUI.shared.addingChannel = $0 })) {
            AddChannelSheet(store: store)
        }
        .sheet(isPresented: Binding(get: { AppUI.shared.newMessage }, set: { AppUI.shared.newMessage = $0 })) {
            NewMessageSheet(store: store) { name in selection = .contact(name) }
        }
        .task {
            // Periodic work (e.g. reading the radio's airtime counters once a minute).
            while !Task.isCancelled {
                store.tick()
                try? await Task.sleep(for: .seconds(5))  // the jobs keep their own intervals (reconnection retry: 10 s)
            }
        }
        .onAppear {
            // Reconnect to the last radio used.
            if !lastDevice.isEmpty, store.connection == .disconnected { store.connect(to: lastDevice) }
        }
        .onChange(of: store.connection) { _, state in
            if case .connected(let name) = state {
                lastDevice = name
                store.readRadioSettings()  // battery and settings for the sidebar header (local queries)
            }
        }
        // Messages in the open chat count as unread while MeshMac is in the background or minimized.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.setAppActive(Self.chatsOnScreen)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            store.setAppActive(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in
            store.setAppActive(Self.chatsOnScreen)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { _ in
            store.setAppActive(Self.chatsOnScreen)
        }
        .onChange(of: store.totalUnread) { _, total in
            NSApp.dockTile.badgeLabel = total > 0 ? String(total) : nil
        }
        // Demo screenshots (`--demo --screenshots`): the capture run switches screens through here.
        .onReceive(Demo.commands.publisher(for: Demo.commandName)) { note in
            switch note.userInfo?["command"] as? Demo.Command {
            case .open(let id)?: openWindow(id: id)
            case .select(let chat)?: selection = chat
            case nil: break
            }
        }
    }
}
