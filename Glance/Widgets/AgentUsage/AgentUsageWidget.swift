import SwiftUI

/// Two stacked rows per provider -- session over week -- so the pair reads as
/// one unit at a glance, which a single-line script widget cannot do.
struct AgentUsageWidget: View {
    @EnvironmentObject var configProvider: ConfigProvider
    var config: ConfigData { configProvider.config }

    @StateObject private var viewModel = AgentUsageViewModel()
    @ObservedObject private var pins = AgentUsagePinStore.shared
    @State private var rect: CGRect = CGRect()

    /// Everything declared -- polled, and listed in the popup.
    private var providers: [AgentUsageProvider] { AgentUsageProvider.all(from: config) }
    /// The subset drawn in the bar, after any popup toggles.
    private var pinned: [AgentUsageProvider] { providers.filter(pins.isPinned) }
    private var interval: TimeInterval { TimeInterval(config["interval"]?.intValue ?? 60) }
    private var showLabel: Bool { config["show-label"]?.boolValue ?? true }
    private var warnAt: Int { config["warning-level"]?.intValue ?? 75 }
    /// Bar type size. The percentages are the payload, so they scale from
    /// this and the window caption sits a little under it.
    private var fontSize: CGFloat { CGFloat(config["font-size"]?.doubleValue ?? 11) }
    private var criticalAt: Int { config["critical-level"]?.intValue ?? 90 }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(pinned) { provider in
                row(provider, viewModel.readings[provider.key])
            }
        }
        .background(
            GeometryReader { g in
                Color.clear
                    .onAppear { rect = g.frame(in: .global) }
                    .onChange(of: g.frame(in: .global)) { _, new in rect = new }
            }
        )
        .experimentalConfiguration()
        .frame(maxHeight: .infinity)
        .background(.black.opacity(0.001))
        .onTapGesture {
            MenuBarPopup.show(rect: rect, id: "agentusage") {
                AgentUsagePopup(providers: providers, readings: viewModel.readings,
                                warnAt: warnAt, criticalAt: criticalAt)
            }
        }
        .onAppear { viewModel.configure(providers: providers, interval: interval) }
        .onChange(of: providers) { _, new in
            viewModel.configure(providers: new, interval: interval)
        }
    }

    private func row(_ provider: AgentUsageProvider, _ reading: AgentUsageReading?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: provider.symbol)
                .font(.system(size: fontSize + 2, weight: .semibold))
                .foregroundStyle(provider.tint)

            VStack(alignment: .leading, spacing: 0) {
                metric("5h", reading?.session)
                metric("7d", reading?.week)
            }
            .fixedSize()
        }
        .opacity(reading?.failed == true ? 0.45 : 1)
        .help(reading?.failed == true ? "\(provider.label): unavailable" : provider.label)
    }

    private func metric(_ caption: String, _ percent: Int?) -> some View {
        HStack(spacing: 3) {
            if showLabel {
                Text(caption)
                    .font(.system(size: fontSize - 2, weight: .medium))
                    .foregroundStyle(.foregroundOutside.opacity(0.55))
                    .frame(width: fontSize + 4, alignment: .leading)
            }
            Text(percent.map { "\($0)%" } ?? "--")
                .font(.system(size: fontSize, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color(for: percent))
                .frame(width: fontSize * 2.9, alignment: .trailing)
        }
    }

    private func color(for percent: Int?) -> Color {
        guard let p = percent else { return .foregroundOutside.opacity(0.5) }
        if p >= criticalAt { return .red }
        if p >= warnAt { return .yellow }
        return .foregroundOutside
    }
}
