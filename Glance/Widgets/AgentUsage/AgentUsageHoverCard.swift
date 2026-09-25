import SwiftUI

struct AgentUsageHoverCard: View {
    private static let contentWidth: CGFloat = 280
    private static let providerIconSize: CGFloat = 20

    let provider: AgentUsageProvider
    let presentation: AgentUsageProviderPresentation

    @Environment(\.appearance) private var appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            AgentUsageWindowView(presentation: presentation.fiveHour)
            AgentUsageWindowView(presentation: presentation.sevenDay)

            Label(
                presentation.sourceAgeText ?? "No confirmed source",
                systemImage: "clock.arrow.circlepath"
            )
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(appearance.foregroundColor.opacity(0.72))
        }
        .frame(width: Self.contentWidth)
        .padding(16)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            ProviderMark(provider: provider, size: Self.providerIconSize)

            VStack(alignment: .leading, spacing: 2) {
                Text(provider.label)
                    .font(.system(size: 13, weight: .semibold))

                Text(presentation.statusLabel ?? "FRESH")
                    .font(.system(size: 10, weight: .bold))

                if let reason = presentation.reason {
                    Text(reason)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(appearance.foregroundColor.opacity(0.72))
                }
            }

            Spacer(minLength: 8)
        }
    }
}
