import MeshCoreKit
import MeshStore
import SwiftUI

/// One window for everything about the radio's surroundings: noise, repeaters (both directions), airtime,
/// packets, farthest nodes and activity. Listening only, except Discovery (asks first). "Live" asks the radio
/// every 3 seconds instead of once a minute (local queries, nothing transmitted) and turns off when the window closes.
struct SignalView: View {
    let store: MeshStore
    @State private var confirmDiscovery = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let date = timeline.date
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    noise
                    repeaters(at: date)
                    airtime
                    packets(at: date)
                    farthest
                    activity(at: date)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 520, idealWidth: 600, minHeight: 420, idealHeight: 720)
        .onDisappear { store.closeSpotFinder() }
        .task {
            // Drives the readings: every 3 s while Live is on, once a minute otherwise (MeshStore.tick).
            while !Task.isCancelled {
                store.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .confirmationDialog("Discover nearby repeaters?", isPresented: $confirmDiscovery) {
            Button("Send discovery") { store.discoverRepeaters() }
        } message: {
            Text("Sends one short packet, heard only by nodes in direct range. Each nearby repeater answers once.")
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack {
            Text("Signal").font(.title2).bold()
            Spacer()
            Toggle(isOn: Binding(get: { store.spotFinderOpen }, set: { $0 ? store.openSpotFinder() : store.closeSpotFinder() })) {
                Text(store.spotFinderOpen ? "Live · every 3 s" : "Live")
            }
            .toggleStyle(.switch)
            .disabled(!store.connection.isConnected || !store.capabilities.supports(.discoveryAndStats))
            .help("Read the radio every 3 seconds while you move it around. Nothing is transmitted.")
        }
    }

    @ViewBuilder private var noise: some View {
        let live = store.spotFinderOpen ? store.liveNoise : []
        if let reported = live.last?.dBm ?? store.airtimeReport()?.noiseFloor {
            section("Noise floor") {
                NoiseFloorView(reported: reported, reportedHistory: live.isEmpty ? store.noiseHistory : live, model: store.device?.model)
            }
        }
    }

    private struct RepeaterRow: Identifiable {
        var id: String { label }
        var label: String
        var latest: Double?
        var trend: String
        var average: Double?
        var packets: Int
        var theyHearMe: Double?
    }

    /// One row per repeater: what I hear (last hour average, latest, trend while Live) and what it hears of me.
    private func rows(at date: Date) -> [RepeaterRow] {
        let live = store.spotFinderReport(at: date)
        var rows: [String: RepeaterRow] = [:]
        for r in store.directRepeaters(at: date) {
            rows[r.label] = RepeaterRow(label: r.label, latest: nil, trend: "", average: r.averageSNR, packets: r.packets, theyHearMe: nil)
        }
        for r in live.repeaters {
            var row = rows[r.label] ?? RepeaterRow(label: r.label, latest: nil, trend: "", average: nil, packets: 0, theyHearMe: nil)
            row.latest = r.snr
            if let first = r.firstSNR { row.trend = r.snr - first >= 1 ? "↑" : first - r.snr >= 1 ? "↓" : "" }
            rows[r.label] = row
        }
        if case .answers(let found) = store.discoveryStatus(at: date) {
            for f in found {
                var row = rows[f.label] ?? RepeaterRow(label: f.label, latest: f.iHearThem, trend: "", average: nil, packets: 0, theyHearMe: nil)
                row.theyHearMe = f.theyHearMe
                if row.latest == nil { row.latest = f.iHearThem }
                rows[f.label] = row
            }
        }
        return rows.values.sorted { ($0.latest ?? $0.average ?? -99, $1.label) > ($1.latest ?? $1.average ?? -99, $0.label) }
    }

    private func repeaters(at date: Date) -> some View {
        let list = rows(at: date)
        return section("Repeaters heard directly") {
            if let best = list.first, let snr = best.latest ?? best.average {
                let margin = snr - SpotFinderReport.decodeLimit
                Text("Best: \(best.label) · margin \(margin, specifier: "%.1f") dB above the decoding limit")
                    .foregroundStyle(margin >= 5 ? .green : margin >= 0 ? .orange : .red)
                    .font(.callout)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    Text("Repeater")
                    Text("I hear them (SNR dB)")
                        .help("How well your radio hears this repeater: average over the last hour; the latest reading and its trend while Live is on")
                    Text("They hear me (SNR dB)")
                        .help("How well this repeater heard you, from Discover who hears me…")
                    Text("Packets")
                }
                .font(.caption).foregroundStyle(.secondary)
                Divider().gridCellColumns(4)
                ForEach(list) { row in
                    GridRow {
                        Text(row.label).lineLimit(1).truncationMode(.middle)
                        Text(iHear(row)).monospacedDigit()
                        Text(row.theyHearMe.map { String(format: "%.1f", $0) } ?? "—").monospacedDigit()
                        Text(row.packets > 0 ? "\(row.packets)" : "—").monospacedDigit()
                    }
                }
            }
            if list.isEmpty { Text("None heard yet. Packets from repeaters will fill this list.").foregroundStyle(.secondary) }
            HStack {
                Button("Discover who hears me…") { confirmDiscovery = true }
                    .disabled(!store.connection.isConnected || !store.capabilities.supports(.discoveryAndStats))
                discoveryState(at: date)
            }
        }
    }

    private func iHear(_ row: RepeaterRow) -> String {
        var parts: [String] = []
        if let latest = row.latest { parts.append(String(format: "%.1f", latest) + (row.trend.isEmpty ? "" : " " + row.trend)) }
        if let average = row.average { parts.append(String(format: "avg %.1f", average)) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    @ViewBuilder private func discoveryState(at date: Date) -> some View {
        switch store.discoveryStatus(at: date) {
        case .waiting: Text("waiting for answers…").foregroundStyle(.secondary)
        case .noAnswers: Text("no answers (repeaters allow 4 discoveries per 2 min)").foregroundStyle(.secondary)
        default: EmptyView()
        }
    }

    @ViewBuilder private var airtime: some View {
        section("Airtime") {
            if let r = store.airtimeReport() {
                row("Mine · last \(r.minutes) min", "\(r.myAirSeconds) s · \(String(format: "%.1f", r.myPercent))%"
                    + (r.limitPercent.map { " of \(Int($0))% allowed" } ?? ""))
                if let limit = r.limitPercent, r.myPercent > limit {
                    Label("Over the \(Int(limit))% duty-cycle limit for 869.4-869.65 MHz", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                row("Channel busy", String(format: "%.1f%%", r.channelBusyPercent))
            } else if !store.capabilities.supports(.discoveryAndStats) {
                Text("Airtime and noise readings need companion firmware 1.10 or later.").foregroundStyle(.secondary)
            } else {
                Text("Measuring… (first reading after a minute)").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func packets(at date: Date) -> some View {
        section("Packets") {
            if store.spotFinderOpen {
                let r = store.spotFinderReport(at: date)
                row("Since Live was turned on", "\(r.received) received · \(r.errors) with errors"
                    + (r.received + r.errors > 0 ? String(format: " (%.1f%%)", Double(r.errors) / Double(r.received + r.errors) * 100) : ""))
            } else {
                Text("Turn on Live to count packets and errors.").foregroundStyle(.secondary)
            }
        }
    }

    private var farthest: some View {
        section("Farthest heard · since connecting") {
            let list = store.farthest()
            if list.isEmpty { Text("Nothing heard yet").foregroundStyle(.secondary) }
            ForEach(list, id: \.name) { node in
                row(node.name, ["\(node.hops) hop\(node.hops == 1 ? "" : "s")", node.kilometres.map { "\($0) km" }, node.kind.rawValue]
                    .compactMap { $0 }.joined(separator: " · "))
            }
            if store.device?.latitude == nil {
                Text("Set your radio's position to see distances.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func activity(at date: Date) -> some View {
        section("Activity · last 10 min") {
            let list = store.activity(at: date)
            if list.isEmpty { Text("Quiet").foregroundStyle(.secondary) }
            ForEach(list, id: \.label) { item in row(item.label, "\(item.count)") }
        }
    }

    // MARK: Helpers

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}
