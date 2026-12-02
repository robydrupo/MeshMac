import MeshCoreKit
import MeshStore
import SwiftUI

/// Ping button and the result of the last ping (round trip and SNR at every hop).
struct PingSection: View {
    let store: MeshStore
    let contact: Contact
    let date: Date
    let onPing: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("Ping…", action: onPing).disabled(!store.connection.isConnected)
                Spacer()
                status
            }
            if case .answered(let name, _, let hops) = store.pingStatus(at: date), name == contact.name {
                ForEach(Array(hops.enumerated()), id: \.offset) { _, hop in
                    HStack {
                        Text("\(hop.from) → \(hop.to)").lineLimit(1)
                        Spacer()
                        Text("SNR \(hop.snr, specifier: "%.1f")").monospacedDigit()
                            .foregroundStyle(hop.snr >= -5 ? .green : hop.snr >= -10 ? .orange : .red)
                    }
                    .font(.callout)
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var status: some View {
        switch store.pingStatus(at: date) {
        case .waiting(let name) where name == contact.name: Text("Waiting for an answer…").foregroundStyle(.secondary)
        case .noAnswer(let name) where name == contact.name: Text("No answer").foregroundStyle(.red)
        case .answered(let name, let roundTrip, _) where name == contact.name:
            Text("Answered · round trip \(roundTrip, specifier: "%.1f") s").foregroundStyle(.green)
        default: EmptyView()
        }
    }
}
