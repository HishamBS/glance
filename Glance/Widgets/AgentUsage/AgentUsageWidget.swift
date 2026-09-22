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
    /// Four bands, green through red. warning-level and critical-level were
    /// already the yellow and red edges; notice-level is where green gives up.
    private var noticeAt: Int { config["notice-level"]?.intValue ?? 50 }
    private var warnAt: Int { config["warning-level"]?.intValue ?? 75 }
    /// Caption type size. The meters carry the reading now, so this only
    /// sizes the window captions beside them.
    private var fontSize: CGFloat { CGFloat(config["font-size"]?.doubleValue ?? 11) }
    /// The meters are the payload, so they get their own size rather than
    /// trailing the type scale. Two stacked at 4pt with a 2pt gap occupy the
    /// same optical height as the battery body next to them.
    private var meterWidth: CGFloat { CGFloat(config["meter-width"]?.doubleValue ?? 26) }
    private var meterHeight: CGFloat { CGFloat(config["meter-height"]?.doubleValue ?? 4) }
    /// The logo is the thing you aim at, so it gets its own knob rather than
    /// trailing the number size.
    private var iconSize: CGFloat { CGFloat(config["icon-size"]?.doubleValue ?? Double(fontSize + 9)) }
    /// The badge separates two accounts of one vendor -- unreadable, it does
    /// nothing at all, so it scales with the logo and has a floor.
    private var badgeScale: CGFloat { CGFloat(config["badge-scale"]?.doubleValue ?? 0.62) }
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
            ProviderMark(provider: provider, size: iconSize, badgeScale: badgeScale)

            VStack(alignment: .leading, spacing: 2) {
                metric("5h", reading?.session)
                metric("7d", reading?.week)
            }
            .fixedSize()
        }
        .opacity(reading?.failed == true ? 0.45 : 1)
        .help(reading?.failed == true ? "\(provider.label): unavailable" : provider.label)
    }

    /// A window reads as a fill level, the way a battery does. At bar scale a
    /// two-digit percentage is several times the ink of the meter beside it
    /// and says nothing the fill does not; the number belongs in the popup,
    /// where there is room to label it and print when it resets.
    private func metric(_ caption: String, _ percent: Int?) -> some View {
        HStack(spacing: 3) {
            if showLabel {
                Text(caption)
                    .font(.system(size: fontSize - 2, weight: .medium))
                    .foregroundStyle(.foregroundOutside.opacity(0.55))
                    .frame(width: fontSize + 4, alignment: .leading)
            }
            UsageMeter(percent: percent, width: meterWidth, height: meterHeight,
                       fill: color(for: percent))
        }
        .help("\(caption): \(percent.map { "\($0)%" } ?? "unavailable")")
    }

    /// How much is left, on the gauge everyone already reads: green while
    /// there is room, red when there is not. The provider is named by its
    /// logo and badge, so hue is free to carry the level instead.
    private func color(for percent: Int?) -> Color {
        guard let p = percent else { return .foregroundOutside.opacity(0.5) }
        if p >= criticalAt { return .red }
        if p >= warnAt { return .orange }
        if p >= noticeAt { return .yellow }
        return .green
    }
}


/// One usage window drawn as a fill level, in the shape the battery widget
/// next to it uses.
///
/// An unknown reading draws an empty track with its outline showing rather
/// than a full one: a provider that cannot answer must never look spent.
struct UsageMeter: View {
    let percent: Int?
    let width: CGFloat
    let height: CGFloat
    let fill: Color

    private var fraction: CGFloat { CGFloat(min(max(percent ?? 0, 0), 100)) / 100 }

    /// Most readings sit in the single digits, where a proportional fill is
    /// one pixel and the track is the only thing anyone sees. The track takes
    /// the band colour too, so the meter reads green at 2% rather than as an
    /// anonymous grey pill with a dot on it.

    /// A reading that is present but tiny still gets a visible sliver, so
    /// "barely used" and "no answer" are not the same picture.
    private var fillWidth: CGFloat {
        guard let percent, percent > 0 else { return 0 }
        return max(height, width * fraction)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(percent == nil
                           ? Color.foregroundOutside.opacity(0.14)
                           : fill.opacity(0.28))
            Capsule()
                .fill(fill)
                .frame(width: fillWidth)
                .animation(.easeOut(duration: 0.4), value: percent)
        }
        .frame(width: width, height: height)
        .overlay(
            Capsule()
                .strokeBorder(.foregroundOutside.opacity(percent == nil ? 0.4 : 0),
                              lineWidth: 0.5)
        )
    }
}

/// A provider's logo, with its account badge. Falls back to the SF Symbol when
/// no image is configured or the file has gone missing, so a moved logo
/// degrades to an icon rather than a blank gap.
struct ProviderMark: View {
    let provider: AgentUsageProvider
    let size: CGFloat
    var badgeScale: CGFloat = 0.62

    private var loaded: NSImage? {
        guard let path = provider.image,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return NSImage(contentsOfFile: path)
    }

    var body: some View {
        HStack(spacing: 2) {
            if let image = loaded {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: provider.symbol)
                    .font(.system(size: size - 2, weight: .semibold))
                    .foregroundStyle(provider.tint)
                    .frame(width: size, height: size)
            }

            // Beside, not on top: at bar scale an overlaid disc is a handful
            // of pixels fighting the logo underneath it. Set at text size the
            // letter is simply readable.
            if let badge = provider.badge, !badge.isEmpty {
                Text(badge)
                    .font(.system(size: size * badgeScale, weight: .black))
                    .foregroundStyle(provider.badgeTextColor)
            }
        }
    }
}
