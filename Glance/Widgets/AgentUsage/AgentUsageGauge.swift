import SwiftUI

/// How a usage reading becomes a colour, and how it is drawn.
///
/// Both live here because keeping them apart is what broke: the bar and the
/// popup each carried their own threshold chain and their own capsule pair,
/// and only one of each got changed -- so the bar went green-to-red on the
/// level while the popup still painted a healthy row in the vendor's tint,
/// and MiniMax reported 2% in pink.

/// The one place a percentage becomes a colour.
struct AgentUsageBands {
    let notice: Int
    let warning: Int
    let critical: Int

    func color(for percent: Int?, unknown: Color) -> Color {
        guard let p = percent else { return unknown }
        if p >= critical { return .red }
        if p >= warning { return .orange }
        if p >= notice { return .yellow }
        return .green
    }
}

/// The one place a usage window is drawn as a fill level.
struct UsageMeter: View {
    let percent: Int?
    /// nil stretches to the width on offer. The popup rows are full width;
    /// the bar meters are a fixed size set in config.
    var width: CGFloat? = nil
    var height: CGFloat = 4
    let fill: Color

    /// Most readings sit in the single digits, where a proportional fill is
    /// one pixel and the track is the only thing anyone sees. The track takes
    /// the band colour too, so a meter reads green at 2% rather than as an
    /// anonymous grey pill with a dot on it.
    private var track: Color {
        percent == nil ? Color.foregroundOutside.opacity(0.14) : fill.opacity(0.28)
    }

    /// A reading that is present but tiny still gets a visible sliver, so
    /// "barely used" and "no answer" are not the same picture.
    private func fillWidth(in available: CGFloat) -> CGFloat {
        guard let percent, percent > 0 else { return 0 }
        return max(height, available * CGFloat(min(percent, 100)) / 100)
    }

    var body: some View {
        Group {
            if let width {
                capsules(in: width).frame(width: width)
            } else {
                GeometryReader { g in capsules(in: g.size.width) }
            }
        }
        .frame(height: height)
    }

    private func capsules(in available: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(track)
            Capsule()
                .fill(fill)
                .frame(width: fillWidth(in: available))
                .animation(.easeOut(duration: 0.4), value: percent)
        }
        .overlay(
            Capsule()
                .strokeBorder(.foregroundOutside.opacity(percent == nil ? 0.4 : 0),
                              lineWidth: 0.5)
        )
    }
}
