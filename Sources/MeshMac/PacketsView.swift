import MeshStore
import SwiftUI

/// Every packet the radio heard since connecting, decoded. In memory only.
struct PacketsView: View {
    let store: MeshStore
    @State private var filter = ""
    @State private var pathPacket: Int?

    var body: some View {
        // Oldest at the top, newest at the bottom, like a chat; opens at the newest and follows new ones.
        let packets = store.packets().filter { filter.isEmpty || $0.text.localizedCaseInsensitiveContains(filter) }
            ScrollViewReader { proxy in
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
            .defaultScrollAnchor(.bottom)
            .onAppear { if let last = packets.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            .onChange(of: packets.last?.id) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } } }
            }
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
