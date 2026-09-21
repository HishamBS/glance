import SwiftUI

/// Per-provider detail: a labelled bar per window, reset times, and whatever
/// extra meter the provider chose to report.
struct AgentUsagePopup: View {
    let providers: [AgentUsageProvider]
    let readings: [String: AgentUsageReading]
    let warnAt: Int
    let criticalAt: Int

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
                Image(systemName: provider.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(provider.tint)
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
                  reading?.session, reading?.sessionResetsIn, provider.tint)
            meter("All models", "7-day window",
                  reading?.week, reading?.weekResetsIn, provider.tint)

            if let label = reading?.extraLabel {
                meter(label, reading?.extraDetail, reading?.extraPercent, nil, provider.tint)
            }
        }
    }

    @ViewBuilder
    private func meter(_ title: String, _ caption: String?, _ percent: Int?,
                       _ resetsIn: String?, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(percent.map { "\($0)%" } ?? "--")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(color(for: percent, tint: tint))
            }
            if let caption, !caption.isEmpty {
                Text(caption).font(.system(size: 10)).opacity(0.45)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(appearance.foregroundColor.opacity(0.12))
                    Capsule()
                        .fill(color(for: percent, tint: tint))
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

    private func color(for percent: Int?, tint: Color) -> Color {
        guard let p = percent else { return .secondary }
        if p >= criticalAt { return .red }
        if p >= warnAt { return .yellow }
        return tint
    }
}
