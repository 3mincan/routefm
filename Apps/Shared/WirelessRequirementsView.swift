import SwiftUI

/// Everything wireless access between RouteFM on a Mac and on an iPhone needs, in one list: shown in
/// the iPhone's Mac Access screen and in the Mac's Phone pane while no phone is connected. Keep it in
/// step with the support page (Website/src/pages/support.astro).
struct WirelessRequirementsView: View {
    struct Requirement: Identifiable {
        let id: String
        let systemImage: String
        let title: LocalizedStringKey
        let detail: LocalizedStringKey
    }

    static let requirements = [
        Requirement(id: "account", systemImage: "person.crop.circle",
                    title: "Same Apple Account",
                    detail: "The iPhone and the Mac are signed into the same Apple Account, with iCloud turned on. Only then can they connect, and the connection is encrypted."),
        Requirement(id: "network", systemImage: "wifi",
                    title: "Same Wi‑Fi Network",
                    detail: "Both are on the same network, and it lets devices see each other. Guest, hotel and some office networks don’t."),
        Requirement(id: "local-network", systemImage: "network",
                    title: "Local Network Access",
                    detail: "RouteFM is allowed in Privacy & Security › Local Network, in the iPhone’s Settings and in the Mac’s System Settings."),
        Requirement(id: "open", systemImage: "iphone",
                    title: "RouteFM Open on the iPhone",
                    detail: "With Wireless Access from Mac turned on. If the iPhone locks, sharing pauses after about 30 seconds: use Dim Screen instead."),
    ]

    var body: some View {
        ForEach(Self.requirements) { requirement in
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(requirement.title)
                    Text(requirement.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: requirement.systemImage)
                    .foregroundStyle(.tint)
            }
        }
    }
}
