import AppKit
import CoreImage.CIFilterBuiltins
import MeshStore
import SwiftUI

/// `meshcore://` links inside a message, made clickable. Found when the message is shown, so every message has
/// them, older ones and history too.
enum MessageLinks {
    static func text(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        guard text.contains("meshcore://") else { return result }
        for match in text.matches(of: /meshcore:\/\/[^\s<>"]+/) {
            guard let url = URL(string: String(match.output)),
                  let lower = AttributedString.Index(match.range.lowerBound, within: result),
                  let upper = AttributedString.Index(match.range.upperBound, within: result) else { continue }
            result[lower..<upper].link = url
        }
        return result
    }
}

/// What an opened link would add. Nothing is written until Join / Add is pressed.
struct LinkOfferSheet: View {
    let store: MeshStore
    let offer: LinkOffer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch offer.action {
            case .joinChannel(let name, let secret):
                Text("Join the channel \(name)?").font(.headline)
                Text("Key \(secret.prefix(4).map { String(format: "%02x", $0) }.joined())…")
                    .font(.callout.monospaced()).foregroundStyle(.secondary)
                Text("It is added to your radio's channels. Nothing is transmitted.").foregroundStyle(.secondary)
            case .addContact(let name, let key, let type):
                Text("Add \(name) to your contacts?").font(.headline)
                Text("\(type.rawValue.capitalized) · key \(key.prefix(4).map { String(format: "%02x", $0) }.joined())…")
                    .font(.callout.monospaced()).foregroundStyle(.secondary)
                Text("It is added to your radio's contacts, with no route yet. Nothing is transmitted.").foregroundStyle(.secondary)
            case nil:
                Text(offer.problem ?? "").font(.headline)
            }
            ForEach(offer.warnings, id: \.self) { warning in
                Label(warning.prefix(1).uppercased() + warning.dropFirst(), systemImage: "exclamationmark.triangle.fill")
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if offer.action != nil, !store.connection.isConnected {
                Text("Connect to your radio first.").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                if let action = offer.action {
                    Button("Cancel", role: .cancel) { store.dismissLink() }
                        .keyboardShortcut(.cancelAction)
                    Button(action.isChannel ? "Join Channel" : "Add Contact") { store.acceptLink() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!store.connection.isConnected)
                } else {
                    Button("OK") { store.dismissLink() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

private extension LinkOffer.Action {
    var isChannel: Bool { if case .joinChannel = self { true } else { false } }
}

/// A channel's link as a QR code, for the MeshCore phone app to scan from the screen.
struct ChannelQRSheet: View {
    let name: String
    let link: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            Text(name).font(.headline)
            if let image = Self.qrImage(link) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 260, height: 260)
            }
            Text("Scan it with the MeshCore app on a phone to join.").foregroundStyle(.secondary)
            HStack {
                Button("Copy Link") { ChannelActions.copy(link) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    static func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}
