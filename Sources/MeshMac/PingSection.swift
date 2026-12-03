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
                Button("Ping…", action: onPing).disabled(!store.connection.isConnected || store.isPingWaiting(at: date))
                Spacer()
                PingStatusText(store: store, target: contact.name, date: date)
            }
            PingHops(store: store, target: contact.name, date: date)
            if case .noAnswer(let name) = store.pingStatus(at: date), name == contact.name {
                WeakLinkSection(store: store, date: date)
            }
            PingHistoryList(store: store, date: date)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// "Waiting…", "No answer…" or "Answered · round trip …" for the last ping, if it was to `target`.
struct PingStatusText: View {
    let store: MeshStore
    let target: String
    let date: Date

    var body: some View {
        switch store.pingStatus(at: date) {
        case .waiting(let name) where name == target: Text("Waiting for an answer…").foregroundStyle(.secondary)
        case .noAnswer(let name) where name == target:
            Text("No answer")
                .foregroundStyle(.red)
                .help("Lost on the way out or back: the radio can't tell where.")
        case .answered(let name, let roundTrip, _) where name == target:
            Text("Answered · round trip \(roundTrip, specifier: "%.1f") s").foregroundStyle(.green)
        case .cannotPingRoute(let reason): Text("Can't ping this route: \(reason)").foregroundStyle(.secondary)
        default: EmptyView()
        }
    }
}

/// One line per hop of the last answered ping to `target`, with the weakest link marked.
struct PingHops: View {
    let store: MeshStore
    let target: String
    let date: Date

    var body: some View {
        if case .answered(let name, _, let hops) = store.pingStatus(at: date), name == target {
            ForEach(Array(hops.enumerated()), id: \.offset) { _, hop in
                HStack {
                    Text("\(hop.from) → \(hop.to)").lineLimit(1)
                    if hop.weakest {
                        Text("weakest")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.orange.opacity(0.25), in: Capsule())
                            .help("The lowest SNR on this route")
                    }
                    Spacer()
                    Text("SNR \(hop.snr, specifier: "%.1f")").monospacedDigit()
                        .foregroundStyle(hop.snr >= -5 ? .green : hop.snr >= -10 ? .orange : .red)
                }
                .font(.callout)
            }
        }
    }
}

/// Earlier pings, to compare (e.g. before and after moving an antenna). Shown once there are two or more.
struct PingHistoryList: View {
    let store: MeshStore
    let date: Date

    var body: some View {
        let history = store.pingHistory(at: date)
        if history.count > 1 {
            Divider()
            Text("Recent pings").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(history.enumerated()), id: \.offset) { _, result in
                HStack {
                    Text(result.target).lineLimit(1)
                    Spacer()
                    if let snr = result.lowestSNR {
                        Text("lowest SNR \(snr, specifier: "%.1f")").monospacedDigit()
                    } else {
                        Text("no answer").foregroundStyle(.red)
                    }
                }
                .font(.caption)
            }
        }
    }
}

/// After a ping through two or more repeaters got no answer: "Find the Weak Link…", its progress and its result.
struct WeakLinkSection: View {
    let store: MeshStore
    let date: Date
    @State private var confirming = false

    var body: some View {
        let (report, nothing) = store.weakLinkReport(at: date)
        if report == nil, nothing == nil, store.weakLinkUnavailable(at: date) == nil {
            Button("Find the Weak Link…") { confirming = true }
                .disabled(!store.connection.isConnected)
                .help("Pings shorter pieces of this route, one repeater further each time, until one gets no answer")
                .confirmationDialog("Find the weak link?", isPresented: $confirming) {
                    Button("Start") { store.findWeakLink() }
                } message: {
                    Text("Pings shorter pieces of the route and stops at the first without an answer: at most \(store.weakLinkMaxTransmissions()) short transmissions on the mesh.")
                }
        }
        if let nothing {
            Text("Nothing to find: \(nothing)").font(.caption).foregroundStyle(.secondary)
        }
        if let report {
            Divider()
            Text("Weak link").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(report.pieces.enumerated()), id: \.offset) { _, piece in
                HStack {
                    Text("me ↔ \(piece.name)").lineLimit(1)
                    Spacer()
                    switch piece.state {
                    case .waiting: ProgressView().controlSize(.mini)
                    case .answered(let snr): Text("answered · lowest SNR \(snr, specifier: "%.1f")").monospacedDigit().foregroundStyle(.green)
                    case .noAnswer: Text("no answer").foregroundStyle(.red)
                    }
                }
                .font(.callout)
            }
            switch report.verdict {
            case .between(let a, let b)?:
                Label("Weak link between \(a) and \(b)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.callout.bold())
            case .lastOrOneOff(let a, let b)?:
                Label("Weak link between \(a) and \(b), or a one-off loss: every shorter piece answered",
                      systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            case nil: EmptyView()
            }
        }
    }
}
