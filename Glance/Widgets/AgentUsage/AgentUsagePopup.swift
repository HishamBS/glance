import SwiftUI

struct AgentUsagePopup: View {
    private static let presentationRefreshInterval: TimeInterval = 60

    let providers: [AgentUsageProvider]
    @ObservedObject var viewModel: AgentUsageViewModel
    let bands: AgentUsageBands

    @ObservedObject private var pins = AgentUsagePinStore.shared
    @Environment(\.appearance) private var appearance

    var body: some View {
        TimelineView(
            .periodic(from: .now, by: Self.presentationRefreshInterval)
        ) { timeline in
            VStack(alignment: .leading, spacing: 16) {
                if providers.isEmpty {
                    Text("No usage providers configured")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(providers.enumerated()), id: \.element.id) { index, provider in
                        if index > 0 {
                            Divider().opacity(0.2)
                        }
                        providerSection(provider, now: timeline.date)
                    }
                }

                Divider().opacity(0.2)
                refreshControl
            }
        }
        .frame(width: 300)
        .padding(20)
    }

    private func providerSection(_ provider: AgentUsageProvider, now: Date) -> some View {
        let presentation = AgentUsageProviderPresentation.make(
            state: viewModel.states[provider.key] ?? AgentUsageRuntimeState(),
            now: now,
            timeZone: .autoupdatingCurrent,
            bands: bands
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                ProviderMark(provider: provider, size: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.label)
                        .font(.system(size: 13, weight: .semibold))
                    if presentation.statusLabel != nil {
                        AgentUsageStatusLabel(presentation: presentation)
                            .font(.system(size: 10, weight: .bold))
                    }
                    if let reason = presentation.reason {
                        Text(reason)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(appearance.foregroundColor.opacity(0.72))
                    }
                }
                Spacer(minLength: 8)
                pinButton(provider)
            }

            AgentUsageWindowView(presentation: presentation.fiveHour)
            AgentUsageWindowView(presentation: presentation.sevenDay)

            if let sourceAgeText = presentation.sourceAgeText {
                Label(sourceAgeText, systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(appearance.foregroundColor.opacity(0.72))
            }
        }
    }

    private func pinButton(_ provider: AgentUsageProvider) -> some View {
        let isPinned = pins.isPinned(provider)

        return Button {
            pins.setPinned(provider, !isPinned)
        } label: {
            Label(
                isPinned ? "Pinned" : "Pin",
                systemImage: isPinned ? "pin.fill" : "pin"
            )
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(.cyan)
        .accessibilityLabel(isPinned ? "Pinned to menu bar" : "Pin to menu bar")
        .accessibilityValue(isPinned ? "Selected" : "Not selected")
        .accessibilityAddTraits(isPinned ? .isSelected : [])
        .help(isPinned ? "Remove from menu bar" : "Show in menu bar")
    }

    private var refreshControl: some View {
        HStack(spacing: 8) {
            Spacer()
            if viewModel.isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Refreshing usage")
            }
            Button {
                viewModel.refreshNow()
            } label: {
                Label("Refresh now", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .tint(.yellow)
            .foregroundStyle(.black)
            .disabled(viewModel.isRefreshing)
            .accessibilityLabel("Refresh now")
            .accessibilityHint("Fetch current usage for every configured provider")
        }
    }
}
