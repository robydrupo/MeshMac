import MapKit
import MeshCoreKit
import MeshStore
import SwiftUI

/// Window → Mesh Map: every node with a known position. The icon says what it is (repeater, companion, room,
/// sensor), the colour how it was heard (directly, through repeaters, not since connecting). Memory only.
struct MeshMapView: View {
    let store: MeshStore
    @State private var selected: Data?
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        // Ages and hop counts change as packets arrive; refresh every 30 s for the ages.
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let map = store.mapNodes()
            Map(position: $position) {
                if let me = myCoordinate {
                    Annotation("My radio", coordinate: me) {
                        NodeBadge(symbol: "star.fill", colour: .yellow, selected: false)
                    }
                }
                ForEach(map.placed) { node in
                    Annotation(node.name, coordinate: CLLocationCoordinate2D(latitude: node.latitude, longitude: node.longitude)) {
                        NodeBadge(symbol: Self.symbol(node.type), colour: Self.colour(hops: node.hops), selected: selected == node.key)
                            .onTapGesture { selected = node.key }
                            .help(Self.summary(node))
                    }
                }
            }
            .mapControls {
                MapZoomStepper()
                MapCompass()
                MapScaleView()
            }
            .overlay(alignment: .bottomLeading) { Legend().padding(10) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Text("\(map.placed.count) node\(map.placed.count == 1 ? "" : "s") on the map")
                    if map.withoutPosition > 0 {
                        Text("· \(map.withoutPosition) heard without a position")
                    }
                    Spacer()
                    Text("In memory only").foregroundStyle(.tertiary)
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.bar)
            }
        }
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: Binding(get: { store.mapFilter }, set: { store.mapFilter = $0 })) {
                    ForEach(MeshStore.MapFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .help("Which nodes to show")
            }
            ToolbarItem {
                Button { position = .automatic } label: { Label("Show All", systemImage: "arrow.up.left.and.arrow.down.right") }
                    .help("Zoom to fit every node")
            }
        }
        .inspector(isPresented: Binding(get: { selectedContact != nil }, set: { if !$0 { selected = nil } })) {
            if let contact = selectedContact {
                NodeDetailView(store: store, contact: contact)
                    .inspectorColumnWidth(min: 320, ideal: 360)
            }
        }
        .navigationTitle("Mesh Map")
    }

    private var selectedContact: Contact? {
        selected.flatMap { key in store.contacts.first { $0.publicKey == key } }
    }

    private var myCoordinate: CLLocationCoordinate2D? {
        guard let lat = store.device?.latitude, let lon = store.device?.longitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    static func symbol(_ type: ContactType) -> String {
        switch type {
        case .repeater: "antenna.radiowaves.left.and.right"
        case .companion: "person.fill"
        case .room: "building.2.fill"
        case .sensor: "gauge.with.dots.needle.33percent"
        case .unknown: "questionmark"
        }
    }

    static func colour(hops: Int?) -> Color {
        guard let hops else { return .gray }
        return switch hops {
        case 0: .green
        case 1...2: .blue
        case 3...5: .purple
        default: .orange
        }
    }

    static func summary(_ node: MapNode) -> String {
        let heard = switch node.hops {
        case nil: "not heard since connecting"
        case 0: "heard directly"
        case let hops?: "heard through \(hops) hop\(hops == 1 ? "" : "s")"
        }
        let age = node.lastHeardSecondsAgo.map { " · last heard " + Age.text(seconds: $0) } ?? ""
        return "\(node.name) · \(node.type.rawValue) · \(heard)\(age)"
    }
}

/// A round badge: the type's icon on the hop colour.
private struct NodeBadge: View {
    let symbol: String
    let colour: Color
    let selected: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(colour.gradient, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: selected ? 3 : 1.5))
            .shadow(radius: selected ? 4 : 1)
    }
}

private struct Legend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                item("Repeater", MeshMapView.symbol(.repeater), .secondary)
                item("Companion", MeshMapView.symbol(.companion), .secondary)
                item("Room", MeshMapView.symbol(.room), .secondary)
                item("Sensor", MeshMapView.symbol(.sensor), .secondary)
            }
            HStack(spacing: 10) {
                dot("direct", MeshMapView.colour(hops: 0))
                dot("1–2 hops", MeshMapView.colour(hops: 1))
                dot("3–5", MeshMapView.colour(hops: 3))
                dot("6+", MeshMapView.colour(hops: 6))
                dot("not heard", MeshMapView.colour(hops: nil))
            }
        }
        .font(.caption2)
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    private func item(_ label: String, _ symbol: String, _ style: HierarchicalShapeStyle) -> some View {
        Label(label, systemImage: symbol).foregroundStyle(style)
    }

    private func dot(_ label: String, _ colour: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(colour).frame(width: 9, height: 9)
            Text(label)
        }
    }
}
