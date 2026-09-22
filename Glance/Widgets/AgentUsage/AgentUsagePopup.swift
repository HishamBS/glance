import SwiftUI

/// Per-provider detail: a labelled bar per window, reset times, and whatever
/// extra meter the provider chose to report.
struct AgentUsagePopup: View {
    let providers: [AgentUsageProvider]
    let readings: [String: AgentUsageReading]
    let bands: AgentUsageBands

    @ObservedObject var configManager = ConfigManager.shared
    @ObservedObject private var pins = AgentUsagePinStore.shared
    private var appearance: AppearanceConfig { configManager.config.appearance }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(providers.enumerated()), id: \.element.id) { index, provider in
                if index > 0 { Divider().opacity(0.15) }
                section(provider, readings[provider.key])
            }
        }
        .frame(width: 260)
        .padding(22)
    }

    @ViewBuilder
    private func section(_ provider: AgentUsageProvider, _ reading: AgentUsageReading?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ProviderMark(provider: provider, size: 20)
                Text(provider.label)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Toggle("", isOn: pins.binding(for: provider))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .help("show in the bar")
                if reading?.failed == true {
                    Text("unavailable")
                        .font(.system(size: 10))
                        .opacity(0.45)
                }
            }

            meter("Session", "5-hour rolling window",
                  reading?.session, reading?.sessionResetsIn)
            meter("All models", "7-day window",
                  reading?.week, reading?.weekResetsIn)

            if let label = reading?.extraLabel {
                meter(label, reading?.extraDetail, reading?.extraPercent, nil)
            }
        }
    }

    @ViewBuilder
    private func meter(_ title: String, _ caption: String?, _ percent: Int?,
                       _ resetsIn: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(percent.map { "\($0)%" } ?? "--")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(color(for: percent))
            }
            if let caption, !caption.isEmpty {
                Text(caption).font(.system(size: 10)).opacity(0.45)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(appearance.foregroundColor.opacity(0.12))
                    Capsule()
                        .fill(color(for: percent))
                        .frame(width: g.size.width * CGFloat(min(max(percent ?? 0, 0), 100)) / 100)
                        .animation(.easeOut(duration: 0.4), value: percent)
                }
            }
            .frame(height: 4)
            if let resetsIn, !resetsIn.isEmpty {
                Text("Resets in \(resetsIn)").font(.system(size: 10)).opacity(0.45)
            }
        }
    }

    /// The same gauge the bar uses. A row painted in the vendor's colour said
    /// which vendor it was -- which the logo beside it already says -- and
    /// said nothing about how much of the window was gone.
    private func color(for percent: Int?) -> Color {
        bands.color(for: percent, unknown: .secondary)
    }
}
