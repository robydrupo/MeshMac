import Foundation
import MeshCoreKit
import Observation

extension MeshStore {
    // MARK: Links


    /// Opens a `meshcore://` link (clicked in a message or opened from another app): only shows what it would add.
    public func openLink(_ text: String) {
        let link: MeshLink
        do {
            guard let parsed = try MeshLink.parse(text) else { return }
            link = parsed
        } catch {
            linkOffer = LinkOffer(problem: "\(error)")
            return
        }
        switch link {
        case .contact(let name, let key, let type):
            linkOffer = LinkOffer(action: .addContact(name: name, publicKey: key, type: type))
        case .channel(var name, let given, let region):
            // Other apps lowercase hashtag names; the key from the name when the link has none.
            if name.hasPrefix("#") { name = name.lowercased() }
            let usual = name.hasPrefix("#") ? ChannelCrypto.hashtagSecret(name) : nil
            guard let secret = given ?? usual else { return }
            if let slot = channelSecrets.first(where: { $0.value == secret })?.key {
                let current = channels.first { $0.index == slot }?.name ?? name
                linkOffer = LinkOffer(problem: "you already have this channel: \(current) in slot \(slot)")
                return
            }
            var offer = LinkOffer(action: .joinChannel(name: name, secret: secret))
            if let usual, secret != usual {
                offer.warnings.append("this is not the usual key of \(name): it is a different channel with the same name")
            }
            linkOffer = offer
            guard let region else { return }
            // The channel's region is a suggestion kept by the phone app; MeshMac never changes the radio's region
            // for it, it only says when the two differ (the radio's default region decides how my messages travel).
            let wanted = RegionScope.normalize(region)
            run { store in
                let radio = store.capabilities.supports(.defaultRegion)
                    ? try await store.client.readDefaultRegion().map(RegionScope.normalize).flatMap { $0.isEmpty ? nil : $0 } : nil
                guard radio != wanted, store.linkOffer == offer else { return }
                let mine = radio.map { "your radio's default region is #\($0)" } ?? "your radio has no default region"
                store.linkOffer?.warnings.append(
                    "this channel's region is #\(wanted), \(mine): messages you send here may not reach everyone in the channel")
            }
        }
    }

    /// Adds what the open link offers (the user accepted it).
    public func acceptLink() {
        guard let action = linkOffer?.action else { return }
        linkOffer = nil
        switch action {
        case .joinChannel(let name, let secret):
            writeChannel(name, secret: secret)
        case .addContact(let name, let key, let type):
            let advertType: AdvertType = switch type {
            case .repeater: .repeater
            case .room: .room
            case .sensor: .sensor
            default: .chat
            }
            run { store in
                try await store.client.addContact(publicKey: key, type: advertType, name: name)
                // The radio now has it with no route; shown at once, without reading every contact again.
                store.contacts.removeAll { $0.publicKey == key }
                store.contacts.append(Contact(publicKey: key, name: name, type: type, routeHops: nil))
            }
        }
    }

    /// Closes the open link without adding anything.
    public func dismissLink() { linkOffer = nil }

    /// The `meshcore://` link that shares a channel.
    public func channelLink(_ name: String) -> String? {
        guard let slot = channels.first(where: { $0.name == name })?.index, let secret = channelSecrets[slot] else { return nil }
        return MeshLink.channelLink(name: name, secret: secret)
    }
}
