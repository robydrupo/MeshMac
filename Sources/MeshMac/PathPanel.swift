import MapKit
import MeshCoreKit
import MeshStore
import SwiftUI

/// The repeaters a message or packet came through, sender to me, with a map of the hops whose position is known.
/// Solid lines join consecutive known hops; dashed lines cross gaps (hops with no known position). "?" marks a
/// guess for a shared ID. Map tiles come from Apple.
struct PathPanel: View {
    let view: PathView
    /// When set (a message's path): offers to ping the route.
    var store: MeshStore?
    var message: ChatMessage?
    /// Smaller inside the copies panel, which adds its own controls above.
    var height: CGFloat = 640
    @State private var confirmPing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Path · \(view.hops.count) hop\(view.hops.count == 1 ? "" : "s")").font(.headline)
            if points.count >= 1 {
                Map(initialPosition: .automatic) {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        Marker(point.title, systemImage: point.symbol, coordinate: point.coordinate).tint(point.tint)
                    }
                    ForEach(Array(zip(points, points.dropFirst()).enumerated()), id: \.offset) { _, pair in
                        MapPolyline(coordinates: [pair.0.coordinate, pair.1.coordinate])
                            .stroke(.blue, style: StrokeStyle(lineWidth: 2, dash: pair.1.gapBefore ? [6, 4] : []))
                    }
                }
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Text("No positions known for this path.").foregroundStyle(.secondary)
            }
            List {
                if let sender = view.sender { row("from", sender) }
                ForEach(Array(view.hops.enumerated()), id: \.offset) { index, hop in
                    row("\(index + 1)", hop.shortLabel,
                        help: hop.label + (hop.candidates.count > 1 ? (hop.placed.map { " · map: \($0.name)?" } ?? "") : ""))
                }
                row("", "me")
            }
            .listStyle(.inset)
            if let store, let message, let route = store.pingRoute(of: message) {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button("Ping This Route…") { confirmPing = true }
                                .disabled(!store.connection.isConnected || store.isPingWaiting(at: timeline.date))
                                .help("Sends a trace to \(route.target) and back, collecting the SNR at every hop")
                            Spacer()
                            PingStatusText(store: store, target: route.target, date: timeline.date)
                        }
                        RouteDiagram(store: store, target: route.target, date: timeline.date)
                        if case .noAnswer(let name) = store.pingStatus(at: timeline.date), name == route.target {
                            WeakLinkSection(store: store, date: timeline.date)
                        }
                    }
                }
                .confirmationDialog("Ping this route?", isPresented: $confirmPing) {
                    Button("Send ping") { store.pingPath(of: message) }
                } message: {
                    Text("Sends a trace me → \((route.names + ["me"]).joined(separator: " → ")): \(route.ids.count + 1) short transmissions on the mesh.")
                }
            }
        }
        .padding()
        .frame(width: 420, height: height)
    }

    /// One line per hop; the full text (every name sharing the ID, where the map puts it) on hover.
    private func row(_ index: String, _ text: String, help: String? = nil) -> some View {
        HStack {
            Text(index).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing).monospacedDigit()
            Text(text).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        }
        .help(help ?? text)
    }

    private struct Point {
        var title: String
        var symbol: String
        var tint: Color
        var coordinate: CLLocationCoordinate2D
        /// True when hops with no known position lie between this point and the previous one.
        var gapBefore: Bool
    }

    private var points: [Point] {
        var result: [Point] = []
        var gap = false
        func add(_ title: String, _ symbol: String, _ tint: Color, _ lat: Double?, _ lon: Double?) {
            guard let lat, let lon else { gap = !result.isEmpty || gap; return }
            result.append(Point(title: title, symbol: symbol, tint: tint,
                                coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), gapBefore: gap && !result.isEmpty))
            gap = false
        }
        if let sender = view.sender { add(sender, "person.fill", .green, view.senderPosition?.lat, view.senderPosition?.lon) }
        for (index, hop) in view.hops.enumerated() {
            let guess = hop.candidates.count > 1
            add("\(index + 1) \(hop.placed?.name ?? hop.label)\(guess ? "?" : "")", "antenna.radiowaves.left.and.right",
                guess ? .orange : .red, hop.placed?.latitude, hop.placed?.longitude)
        }
        add("Me", "house.fill", .blue, view.myPosition?.lat, view.myPosition?.lon)
        return result
    }
}

/// Every copy of a message heard: a fixed-width list of the repeaters my radio heard it from directly, each with
/// its copies, and the selected copy's path on the map. With no copies known it is the single path, as before.
struct MessageCopiesPanel: View {
    let store: MeshStore
    let message: ChatMessage
    @State private var selection: CopyRef?

    struct CopyRef: Hashable {
        var group: Int
        var copy: Int
    }

    var body: some View {
        let groups = store.copyGroups(of: message)
        if groups.isEmpty {
            if let view = store.pathView(of: message) { PathPanel(view: view, store: store, message: message) }
        } else {
            let selected = resolved(groups)
            let copy = groups[selected.group].copies[selected.copy]
            VStack(alignment: .leading, spacing: 8) {
                let copies = groups.reduce(0) { $0 + $1.copies.count }
                Text("Heard \(copies) cop\(copies == 1 ? "y" : "ies") through \(groups.count) repeater\(groups.count == 1 ? "" : "s") in range")
                    .font(.headline)
                    .padding([.top, .horizontal])
                HStack(alignment: .top, spacing: 0) {
                    List(selection: $selection) {
                        ForEach(Array(groups.enumerated()), id: \.offset) { g, group in
                            Section {
                                ForEach(Array(group.copies.enumerated()), id: \.offset) { c, copy in
                                    copyRow(copy).tag(CopyRef(group: g, copy: c))
                                }
                            } header: {
                                groupHeader(group)
                            }
                        }
                    }
                    .listStyle(.sidebar)
                    .frame(width: 240, height: 560)
                    if let view = store.pathView(of: message, copy: copy) {
                        // Ping This Route pings the route of the copy the radio delivered: offer it on that copy only.
                        let delivered = copy.path == message.details?.path
                        PathPanel(view: view, store: delivered ? store : nil, message: delivered ? message : nil, height: 560)
                            .id(selected)
                    } else {
                        Text("Heard straight from the sender · " + String(format: "SNR %.1f", copy.snr))
                            .foregroundStyle(.secondary)
                            .padding()
                            .frame(width: 420, height: 560, alignment: .topLeading)
                    }
                }
            }
        }
    }

    /// The selected copy; at first the one the radio delivered (its route can be pinged), else the first.
    private func resolved(_ groups: [MessageCopyGroup]) -> CopyRef {
        if let selection, selection.group < groups.count, selection.copy < groups[selection.group].copies.count { return selection }
        for (g, group) in groups.enumerated() {
            if let c = group.copies.firstIndex(where: { $0.path == message.details?.path }) { return CopyRef(group: g, copy: c) }
        }
        return CopyRef(group: 0, copy: 0)
    }

    private func groupHeader(_ group: MessageCopyGroup) -> some View {
        let name = group.lastHop.map(store.shortRepeaterLabel) ?? "Direct"
        let full = group.lastHop.map(store.repeaterLabel) ?? "Heard straight from the sender"
        return HStack {
            Text(name).lineLimit(1).truncationMode(.middle)
            Spacer()
            if group.copies.count > 1 { Text("\(group.copies.count)").foregroundStyle(.secondary).monospacedDigit() }
        }
        .help(full)
    }

    private func copyRow(_ copy: MessageCopy) -> some View {
        let hops = copy.path.count
        return HStack {
            Text(hops == 0 ? "from the sender" : "\(hops) hop\(hops == 1 ? "" : "s")")
            Spacer()
            Text(String(format: "SNR %.1f", copy.snr)).foregroundStyle(.secondary).monospacedDigit()
        }
        .help(hops == 0 ? "Heard straight from the sender" : store.pathLabel(copy.path))
    }
}
