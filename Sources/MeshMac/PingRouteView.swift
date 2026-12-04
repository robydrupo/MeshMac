import MeshStore
import SwiftUI

/// Radio → Ping a Route…: pick repeaters in order, ping through them and back the same way, see how far it got.
struct PingRouteView: View {
    let store: MeshStore
    @State private var route: [String] = []
    @State private var sentTarget: String?
    @State private var confirming = false
    @State private var filter = ""

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 16) {
                    choices
                    picked
                }
                .frame(height: 260)
                Divider()
                HStack {
                    Button("Send Ping…") { confirming = true }
                        .disabled(route.isEmpty || !store.connection.isConnected || store.isPingWaiting(at: timeline.date))
                    Spacer()
                    if let sentTarget { PingStatusText(store: store, target: sentTarget, date: timeline.date) }
                }
                if let sentTarget {
                    RouteDiagram(store: store, target: sentTarget, date: timeline.date)
                    if case .noAnswer(let name) = store.pingStatus(at: timeline.date), name == sentTarget {
                        WeakLinkSection(store: store, date: timeline.date)
                    }
                }
                PingHistoryList(store: store, date: timeline.date)
                Spacer(minLength: 0)
            }
            .padding()
        }
        .confirmationDialog("Ping this route?", isPresented: $confirming) {
            Button("Send ping") {
                sentTarget = route.last
                store.pingRoute(route)
            }
        } message: {
            Text("Sends a trace \(trip): \(2 * route.count) short transmissions on the mesh.")
        }
        .frame(minWidth: 560, minHeight: 520)
    }

    /// The repeaters to pick from; those heard directly first, as a route should start with one.
    private var choices: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Repeaters").font(.headline)
            TextField("Filter by name", text: $filter)
                .textFieldStyle(.roundedBorder)
            List(store.pingRouteChoices(matching: filter), id: \.name) { choice in
                HStack {
                    Text(choice.name).lineLimit(1)
                    if choice.heardDirectly {
                        Text("heard directly").font(.caption).foregroundStyle(.green)
                    }
                    Spacer()
                    Button { route.append(choice.name) } label: { Image(systemName: "plus.circle") }
                        .buttonStyle(.borderless)
                        .disabled(route.last == choice.name)
                        .help(route.last == choice.name ? "A repeater can't follow itself" : "Add to the route")
                }
            }
            .listStyle(.inset)
        }
    }

    /// The route being built, in order.
    private var picked: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Route").font(.headline)
            if route.isEmpty {
                Text("Add repeaters in order, starting with one heard directly.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                List {
                    ForEach(Array(route.enumerated()), id: \.offset) { index, name in
                        HStack {
                            Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                            Text(name).lineLimit(1)
                            Spacer()
                            Button { route.remove(at: index) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .help("Remove from the route")
                        }
                    }
                    .onMove { route.move(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.inset)
                Text(trip).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
        }
    }

    /// me → A → B → A → me
    private var trip: String {
        (["me"] + route + route.dropLast().reversed() + ["me"]).joined(separator: " → ")
    }
}
