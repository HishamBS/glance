import SwiftUI

struct AgentUsageBands {
    private static let noticeConfigKey = "notice-level"
    private static let warningConfigKey = "warning-level"
    private static let criticalConfigKey = "critical-level"

    let notice: Int
    let warning: Int
    let critical: Int

    static let standard = Self(notice: 50, warning: 75, critical: 90)

    static func from(config: ConfigData) -> Self {
        Self(
            notice: config[noticeConfigKey]?.intValue ?? standard.notice,
            warning: config[warningConfigKey]?.intValue ?? standard.warning,
            critical: config[criticalConfigKey]?.intValue ?? standard.critical
        )
    }
}

private extension AgentUsageBand {
    func color(unknown: Color) -> Color {
        switch self {
        case .unknown: unknown
        case .normal: .green
        case .notice: .yellow
        case .warning: .orange
        case .critical: .red
        }
    }
}

/// Shared provider-status rendering keeps semantic severity consistent across
/// the menu bar, popup, and hover card while inheriting each surface's neutral style.
struct AgentUsageStatusLabel: View {
    let presentation: AgentUsageProviderPresentation

    @ViewBuilder
    var body: some View {
        if let statusLabel = presentation.statusLabel {
            if presentation.statusBand == .unknown {
                Text(statusLabel)
            } else {
                Text(statusLabel)
                    .foregroundStyle(presentation.statusBand.color(unknown: .primary))
            }
        }
    }
}

/// Draws semantic usage supplied by the presentation model. The track stays
/// neutral; only the exact proportional fill carries the quota band.
struct UsageMeter: View {
    private static let animationDuration = 0.2

    let model: AgentUsageMeterModel
    var width: CGFloat? = nil
    var height: CGFloat = 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fillColor: Color {
        model.band.color(unknown: .secondary)
    }

    private var fillAnimation: Animation? {
        reduceMotion ? nil : .easeOut(duration: Self.animationDuration)
    }

    var body: some View {
        Group {
            if let width {
                meter(in: width).frame(width: width)
            } else {
                GeometryReader { geometry in
                    meter(in: geometry.size.width)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private func meter(in available: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.secondary.opacity(model.isOutlineOnly ? 0 : 0.18))

            if model.fillFraction > 0 {
                Capsule()
                    .fill(fillColor.opacity(model.isDimmed ? 0.45 : 1))
                    .frame(width: available * CGFloat(model.fillFraction))
            }
        }
        .overlay(
            Capsule().strokeBorder(
                Color.secondary.opacity(model.isOutlineOnly ? 0.65 : 0),
                lineWidth: 0.5
            )
        )
        .animation(fillAnimation, value: model.fillFraction)
    }
}

enum AgentUsageWindowViewMode {
    case compact
    case detail
}

/// Shared quota row for the menu bar, click popup, and the Task 7 hover card.
/// All state-dependent copy and meter behavior arrives pre-rendered.
struct AgentUsageWindowView: View {
    let presentation: AgentUsageWindowPresentation
    var mode: AgentUsageWindowViewMode = .detail
    var meterWidth: CGFloat? = nil
    var meterHeight: CGFloat = 5
    var compactFontSize: CGFloat = 9

    private var semanticColor: Color {
        presentation.meter.band.color(unknown: .secondary)
    }

    var body: some View {
        Group {
            switch mode {
            case .compact:
                compactRow
            case .detail:
                detailRow
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(presentation.title) usage")
        .accessibilityValue(accessibilityValue)
    }

    private var compactRow: some View {
        HStack(spacing: 3) {
            Text(presentation.title)
                .font(.system(size: compactFontSize, weight: .medium))
                .foregroundStyle(.foregroundOutside.opacity(0.65))
                .frame(width: compactFontSize * 1.8, alignment: .leading)

            UsageMeter(
                model: presentation.meter,
                width: meterWidth,
                height: meterHeight
            )

            Text(presentation.compactText ?? "")
                .font(.system(size: compactFontSize, weight: .bold))
                .foregroundStyle(semanticColor)
                .frame(width: compactFontSize * 2.5, alignment: .leading)
        }
        .help(accessibilityValue)
    }

    private var detailRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(presentation.title)
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(presentation.percentText)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(semanticColor)
                if let label = presentation.meter.label {
                    Text(label)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(semanticColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(semanticColor.opacity(0.14), in: Capsule())
                }
            }

            UsageMeter(model: presentation.meter, height: meterHeight)

            Text(presentation.resetText)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private var accessibilityValue: String {
        [presentation.percentText, presentation.meter.label, presentation.resetText]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}
