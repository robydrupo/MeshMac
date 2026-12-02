import MeshStore
import SwiftUI

/// Every packet the radio heard since connecting, decoded. In memory only.
struct PacketsView: View {
    let store: MeshStore
    @State private var filter = ""
    @State private var pathPacket: Int?

    var body: some View {
        let packets = store.packets().reversed().filter { filter.isEmpty || $0.text.localizedCaseInsensitiveContains(filter) }
            List(packets) { packet in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(packet.kind).bold()
                        Text(packet.route).foregroundStyle(.secondary)
                        if let copy = packet.copy { Text("copy \(copy)").foregroundStyle(.orange) }
                        Spacer()
                        Text(packet.date, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary)
                    }
                    if let path = packet.path { Text(path).font(.callout) }
                    HStack {
                        if let details = packet.details { Text(details).font(.callout) }
                        Spacer()
                        Text("SNR \(packet.snr, specifier: "%.1f")").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
                .textSelection(.enabled)
                .contentShape(Rectangle())
                .onTapGesture { if packet.path?.hasPrefix("via") == true { pathPacket = packet.id } }
                .popover(isPresented: Binding(get: { pathPacket == packet.id }, set: { if !$0 { pathPacket = nil } })) {
                    if let view = store.pathView(ofPacket: packet.id) { PathPanel(view: view) }
                }
            }
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .top, spacing: 0) {
                TextField("Filter (e.g. advert, Rocca, scoped)", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .padding(8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Text("\(packets.count) packets · in memory only").font(.caption).foregroundStyle(.secondary).padding(6)
            }
    }
}
