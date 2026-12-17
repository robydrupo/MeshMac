import MapKit
import MeshCoreKit
import MeshStore
import SwiftUI

/// What is known about a contact, with a small map when it has a position. In memory only.
struct NodeDetailView: View {
    let store: MeshStore
    let contact: Contact
    @State private var confirmPing = false
    @State private var showRoute = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { timeline in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(contact.name).font(.title2).bold().textSelection(.enabled)
                        Spacer()
                        Text(contact.type.rawValue).foregroundStyle(.secondary)
                    }
                    if let node = coordinate(contact.latitude, contact.longitude) {
                        NodeMap(node: node, me: coordinate(store.device?.latitude, store.device?.longitude), name: contact.name)
                            .frame(height: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    if contact.type.relays {
                        PingSection(store: store, contact: contact, date: timeline.date) { confirmPing = true }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                        ForEach(store.nodeDetails(contact, at: timeline.date).filter { $0.field != "type" }, id: \.field) { line in
                            GridRow {
                                Text(line.field).foregroundStyle(.secondary)
                                Text(line.value.replacingOccurrences(of: "  ", with: " · "))
                                    .font(line.field == "key" ? .caption.monospaced() : .body)
                                    .textSelection(.enabled)
                            }
                            if line.field == "route", let route = store.routeView(of: contact), !route.hops.isEmpty {
                                GridRow {
                                    Text("")
                                    Button("Show on Map") { showRoute = true }
                                        .help("The route your messages to \(contact.name) follow, on a map")
                                        .popover(isPresented: $showRoute) { PathPanel(view: route) }
                                }
                            }
                        }
                    }
                }
                .padding()
            }
        }
        .navigationTitle(contact.name)
        .confirmationDialog("Ping \(contact.name)?", isPresented: $confirmPing) {
            Button("Send ping") { store.ping(contact.name) }
        } message: {
            Text("Sends a trace along the route and back: \(store.pingTransmissions(contact)) short transmissions on the mesh.")
        }
    }

    private func coordinate(_ lat: Double?, _ lon: Double?) -> CLLocationCoordinate2D? {
        guard let lat, let lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

/// The node, and me with a dashed line between us when my position is set. Map tiles come from Apple.
private struct NodeMap: View {
    let node: CLLocationCoordinate2D
    let me: CLLocationCoordinate2D?
    let name: String

    var body: some View {
        Map(initialPosition: .automatic) {
            Marker(name, systemImage: "antenna.radiowaves.left.and.right", coordinate: node)
            if let me {
                Marker("Me", systemImage: "person.fill", coordinate: me).tint(.blue)
                MapPolyline(coordinates: [me, node])
                    .stroke(.blue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
        }
        .mapStyle(.standard(elevation: .realistic))
        .onTapGesture(count: 2) {
            MKMapItem(placemark: MKPlacemark(coordinate: node)).openInMaps()
        }
        .help("Double-click to open in Apple Maps")
    }
}
