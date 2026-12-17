import MapKit
import MeshCoreKit
import MeshStore
import SwiftUI

/// The repeaters a message or packet came through, sender to me, with a map of the hops whose position is known.
/// Solid lines join consecutive known hops; dashed lines cross gaps (hops with no known position). "?" marks a
/// guess for a shared ID. Map tiles come from Apple.
struct PathPanel<Accessory: View>: View {
    let view: PathView
    /// When set (a message's path): offers to ping the route.
    var store: MeshStore?
    var message: ChatMessage?
    /// Shown under the title (the copies panel puts its copy menu there).
    @ViewBuilder var accessory: Accessory
    @State private var confirmPing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(view.outward ? "Route to \(view.sender ?? "")" : "Path") · \(view.hops.count) hop\(view.hops.count == 1 ? "" : "s")")
                    .font(.headline)
                Spacer()
                if let store, let message, let route = store.pingRoute(of: message) {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Button("Ping This Route…") { confirmPing = true }
                            .disabled(!store.connection.isConnected || store.isPingWaiting(at: timeline.date))
                            .help("Sends a trace to \(route.target) and back, collecting the SNR at every hop")
                    }
                    .fixedSize()
                    .confirmationDialog("Ping this route?", isPresented: $confirmPing) {
                        Button("Send ping") { store.pingPath(of: message) }
                    } message: {
                        Text("Sends a trace me → \((route.names + ["me"]).joined(separator: " → ")): \(route.ids.count + 1) short transmissions on the mesh.")
                    }
                }
            }
            accessory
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
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Text("No positions known for this path.").foregroundStyle(.secondary)
            }
            // Plain rows sized to the path; only a long path scrolls.
            let rows = VStack(alignment: .leading, spacing: 4) {
                if view.outward { row("", "me") } else if let sender = view.sender { row("from", sender) }
                ForEach(Array(view.hops.enumerated()), id: \.offset) { index, hop in
                    row("\(index + 1)", hop.shortLabel,
                        help: hop.label + (hop.candidates.count > 1 ? (hop.placed.map { " · map: \($0.name)?" } ?? "") : ""))
                }
                if view.outward, let sender = view.sender { row("to", sender) } else if !view.outward { row("", "me") }
            }
            if view.hops.count > 12 {
                ScrollView { rows.frame(maxWidth: .infinity, alignment: .leading) }.frame(height: 300)
            } else {
                rows
            }
            if let store, let message, let route = store.pingRoute(of: message) {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    VStack(alignment: .leading, spacing: 6) {
                        PingStatusText(store: store, target: route.target, date: timeline.date)
                        RouteDiagram(store: store, target: route.target, date: timeline.date)
                        if case .noAnswer(let name) = store.pingStatus(at: timeline.date), name == route.target {
                            WeakLinkSection(store: store, date: timeline.date)
                        }
                    }
                }
            }
        }
        .padding()
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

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
        let me = { add("Me", "house.fill", .blue, view.myPosition?.lat, view.myPosition?.lon) }
        let other = {
            if let sender = view.sender { add(sender, "person.fill", .green, view.senderPosition?.lat, view.senderPosition?.lon) }
        }
        view.outward ? me() : other()
        for (index, hop) in view.hops.enumerated() {
            let guess = hop.candidates.count > 1
            add("\(index + 1) \(hop.placed?.name ?? hop.label)\(guess ? "?" : "")", "antenna.radiowaves.left.and.right",
                guess ? .orange : .red, hop.placed?.latitude, hop.placed?.longitude)
        }
        view.outward ? other() : me()
        return result
    }
}

extension PathPanel where Accessory == EmptyView {
    init(view: PathView, store: MeshStore? = nil, message: ChatMessage? = nil) {
        self.init(view: view, store: store, message: message) { EmptyView() }
    }
}

/// Every copy of a message heard: a pop-up menu of the copies, one section per repeater my radio heard directly,
/// above the selected copy's path. With one copy there is nothing to choose; with none known, the single path.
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
            if let view = store.pathView(of: message, copy: copy) {
                // Ping This Route pings the route of the copy the radio delivered: offer it on that copy only.
                let delivered = copy.path == message.details?.path
                PathPanel(view: view, store: delivered ? store : nil, message: delivered ? message : nil) {
                    copyMenu(groups, selected: selected)
                }
                .id(selected)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Heard straight from the sender").font(.headline)
                    copyMenu(groups, selected: selected)
                    Text(String(format: "SNR %.1f", copy.snr)).foregroundStyle(.secondary)
                }
                .padding()
                .frame(width: 420, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func copyMenu(_ groups: [MessageCopyGroup], selected: CopyRef) -> some View {
        // One line per copy, fewest hops first: each line names its last repeater, so no section titles.
        let refs = groups.indices.flatMap { g in groups[g].copies.indices.map { CopyRef(group: g, copy: $0) } }
            .sorted { a, b in
                let (x, y) = (groups[a.group].copies[a.copy], groups[b.group].copies[b.copy])
                return x.path.count != y.path.count ? x.path.count < y.path.count : x.snr > y.snr
            }
        if refs.count > 1 {
            let current = groups[selected.group]
            Picker("Heard \(refs.count) copies:", selection: Binding(get: { selected }, set: { selection = $0 })) {
                ForEach(refs, id: \.self) { ref in
                    Text(title(groups[ref.group], groups[ref.group].copies[ref.copy])).tag(ref)
                }
            }
            .pickerStyle(.menu)
            .help(current.lastHop.map { "Last through " + store.repeaterLabel($0) + " · " + store.pathLabel(current.copies[selected.copy].path) }
                  ?? "Heard straight from the sender")
        }
    }

    /// `12 hops, last through Rocca · SNR -13.0 · delivered`; a shared ID shows its first name and how many others
    /// share it.
    private func title(_ group: MessageCopyGroup, _ copy: MessageCopy) -> String {
        let hops = copy.path.count
        let route = group.lastHop.map { "\(hops) hop\(hops == 1 ? "" : "s"), last through " + store.shortRepeaterLabel($0) }
            ?? "straight from the sender"
        let delivered = copy.path == message.details?.path ? " · delivered" : ""
        return route + " · " + String(format: "SNR %.1f", copy.snr) + delivered
    }

    /// The selected copy; at first the one the radio delivered (its route can be pinged), else the first.
    private func resolved(_ groups: [MessageCopyGroup]) -> CopyRef {
        if let selection, selection.group < groups.count, selection.copy < groups[selection.group].copies.count { return selection }
        for (g, group) in groups.enumerated() {
            if let c = group.copies.firstIndex(where: { $0.path == message.details?.path }) { return CopyRef(group: g, copy: c) }
        }
        return CopyRef(group: 0, copy: 0)
    }
}
