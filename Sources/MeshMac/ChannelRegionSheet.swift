import MeshCoreKit
import MeshStore
import SwiftUI

/// Sets or removes a channel's own region: my messages in that channel go out with it, everything else keeps the
/// radio's default region (which this never changes).
struct ChannelRegionSheet: View {
    let store: MeshStore
    let channel: ChannelSlot
    @State private var region = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Region for \(channel.name)").font(.headline)
            TextField("Region, e.g. #it-laz", text: $region)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            Text("Your messages in this channel go out with this region. Other channels, direct messages and adverts keep your radio's default region, which is not changed. What you receive does not depend on it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if store.channelRegions[channel.index] != nil {
                    Button("Remove Region") {
                        store.setChannelRegion(channel.name, region: nil)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(RegionScope.normalize(region).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { region = store.channelRegions[channel.index].map { "#" + $0 } ?? "" }
    }

    private func save() {
        guard !RegionScope.normalize(region).isEmpty else { return }
        store.setChannelRegion(channel.name, region: region)
        dismiss()
    }
}
