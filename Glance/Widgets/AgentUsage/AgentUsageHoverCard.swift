import SwiftUI

struct AgentUsageHoverCard: View {
    private static let presentationRefreshInterval: TimeInterval = 60
    private static let defaultNoticeLevel = 50
    private static let defaultWarningLevel = 75
    private static let defaultCriticalLevel = 90

    let provider: AgentUsageProvider
    @ObservedObject var viewModel: AgentUsageViewModel
    @ObservedObject var configProvider: ConfigProvider
    let onPresentationChange: () -> Void

    var body: some View {
        TimelineView(
            .periodic(from: .now, by: Self.presentationRefreshInterval)
        ) { timeline in
            let presentation = Self.presentation(
                state: viewModel.states[provider.key] ?? AgentUsageRuntimeState(),
                now: timeline.date,
                timeZone: .autoupdatingCurrent,
                config: configProvider.config
            )

            AgentUsageHoverCardContent(
                provider: provider,
                presentation: presentation,
                onPresentationChange: onPresentationChange
            )
        }
    }

    @MainActor
    static func presentation(
        state: AgentUsageRuntimeState,
        now: Date,
        timeZone: TimeZone,
        config: ConfigData
    ) -> AgentUsageProviderPresentation {
        AgentUsageProviderPresentation.make(
            state: state,
            now: now,
            timeZone: timeZone,
            bands: AgentUsageBands(
                notice: config["notice-level"]?.intValue ?? Self.defaultNoticeLevel,
                warning: config["warning-level"]?.intValue ?? Self.defaultWarningLevel,
                critical: config["critical-level"]?.intValue ?? Self.defaultCriticalLevel
            )
        )
    }
}

struct AgentUsageHoverCardContent: View {
    private static let contentWidth: CGFloat = 280
    private static let providerIconSize: CGFloat = 20

    let provider: AgentUsageProvider
    let presentation: AgentUsageProviderPresentation
    let onPresentationChange: () -> Void

    @Environment(\.appearance) private var appearance

    init(
        provider: AgentUsageProvider,
        presentation: AgentUsageProviderPresentation,
        onPresentationChange: @escaping () -> Void
    ) {
        self.provider = provider
        self.presentation = presentation
        self.onPresentationChange = onPresentationChange
    }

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
        .onAppear {
            onPresentationChange()
        }
        .onChange(of: presentation) {
            onPresentationChange()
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

                if let statusLabel = presentation.statusLabel {
                    Text(statusLabel)
                        .font(.system(size: 10, weight: .bold))
                }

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
