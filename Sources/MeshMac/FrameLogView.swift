import MeshCoreKit
import MeshStore
import SwiftUI

/// Raw frame log (v0.1 feature 7): every frame exchanged with the radio, newest at the bottom.
/// In memory only; cleared when the app quits.
struct FrameLogView: View {
    let store: MeshStore
    @State private var filter = ""
    @State private var hideRxLog = false
    @State private var selection: FrameLogEntry.ID?

    var body: some View {
            ScrollViewReader { proxy in
                List(entries, selection: $selection) { entry in
                    FrameLogRow(entry: entry).id(entry.id)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .defaultScrollAnchor(.bottom)
                .onAppear { if let last = entries.last { proxy.scrollTo(last.id, anchor: .bottom) } }
                .font(.system(.caption, design: .monospaced))
                .onChange(of: store.nextFrameLogID) { _, _ in
                    if let last = entries.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    TextField("Filter", text: $filter)
                        .textFieldStyle(.roundedBorder)
                    Toggle("Hide RX log", isOn: $hideRxLog)
                        .toggleStyle(.checkbox)
                        .help("Hide LOG_RX_DATA: one per packet the radio hears")
                    Button("Clear") { store.clearFrameLog() }
                }
                .padding(8)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Text("\(entries.count) of \(store.frameLog.count) frames · in memory only")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
    }

    private var entries: [FrameLogEntry] {
        store.frameLog.filter { entry in
            if hideRxLog, entry.bytes.first == 0x88 { return false }
            if filter.isEmpty { return true }
            return entry.name.localizedCaseInsensitiveContains(filter)
                || entry.meaning.localizedCaseInsensitiveContains(filter)
                || entry.hex.contains(filter.lowercased())
        }
    }
}

struct FrameLogRow: View {
    let entry: FrameLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(entry.date, format: .dateTime.hour().minute().second())
                    .foregroundStyle(.secondary)
                Image(systemName: entry.direction == .appToRadio ? "arrow.up.right" : "arrow.down.left")
                    .foregroundStyle(entry.direction == .appToRadio ? .blue : .green)
                Text(entry.name).bold()
                Text("\(entry.bytes.count) B").foregroundStyle(.secondary)
            }
            Text(entry.meaning)
                .textSelection(.enabled)
                .lineLimit(3)
                .foregroundStyle(entry.meaning.hasPrefix("not decoded") ? .red : .primary)
            Text(entry.hex)
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}
