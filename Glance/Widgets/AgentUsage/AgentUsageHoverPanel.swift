import AppKit
import SwiftUI

final class AgentUsageHoverPanel: NSPanel {
    private static let screenMargin: CGFloat = 20

    @MainActor
    private static var visiblePanel: AgentUsageHoverPanel?
    @MainActor
    private static var visibleID: String?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func makePanel() -> AgentUsageHoverPanel {
        let panel = AgentUsageHoverPanel(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )

        panel.level = NSWindow.Level(
            rawValue: Int(CGWindowLevelForKey(.floatingWindow))
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.collectionBehavior = [.canJoinAllSpaces]
        return panel
    }

    @MainActor
    static func show<Content: View>(
        rect: CGRect,
        id: String,
        @ViewBuilder content: () -> Content
    ) {
        guard let screen = screen(for: rect) else { return }

        let hostingView = VibrancyHostingView(
            rootView: AgentUsageHoverPanelContent(content: content())
        )
        let contentSize = hostingView.fittingSize
        let origin = PopupGeometry.clampedOrigin(
            anchor: rect,
            content: contentSize,
            screen: screen.frame,
            margin: screenMargin
        )
        let panel = visiblePanel ?? makePanel()

        panel.contentView = hostingView
        panel.setFrame(
            NSRect(origin: origin, size: contentSize),
            display: panel.isVisible
        )
        visiblePanel = panel
        visibleID = id
        panel.orderFrontRegardless()
    }

    @MainActor
    static func hide(id: String) {
        guard visibleID == id else { return }
        visiblePanel?.orderOut(nil)
        visiblePanel?.contentView = nil
        visiblePanel = nil
        visibleID = nil
    }

    @MainActor
    private static func screen(for rect: CGRect) -> NSScreen? {
        let screens = NSScreen.screens
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let pointer = NSEvent.mouseLocation
        return screens.first { $0.frame.contains(center) }
            ?? screens.first { $0.frame.contains(pointer) }
            ?? NSScreen.main
            ?? screens.first
    }
}

private struct AgentUsageHoverPanelContent<Content: View>: View {
    @ObservedObject private var configManager = ConfigManager.shared
    let content: Content

    var body: some View {
        let appearance = configManager.config.appearance
        content
            .popupStyle(appearance, cornerRadius: appearance.popupRoundness)
            .foregroundStyle(appearance.foregroundColor)
            .preferredColorScheme(.dark)
            .environment(\.appearance, appearance)
    }
}
