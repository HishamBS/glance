import AppKit
import SwiftUI

struct AgentUsageHoverRequest: Equatable {
    let providerID: String
    let rect: CGRect
    let presentation: AgentUsageProviderPresentation
}

@MainActor
final class AgentUsageHoverController {
    private let delay: Duration
    private let present: (AgentUsageHoverRequest) -> Void
    private let dismiss: (String) -> Void

    private var currentRequest: AgentUsageHoverRequest?
    private var presentedProviderID: String?
    private var pendingTask: Task<Void, Never>?

    init(
        delay: Duration = .milliseconds(250),
        present: @escaping (AgentUsageHoverRequest) -> Void,
        dismiss: @escaping (String) -> Void
    ) {
        self.delay = delay
        self.present = present
        self.dismiss = dismiss
    }

    deinit {
        pendingTask?.cancel()
        if let presentedProviderID {
            dismiss(presentedProviderID)
        }
    }

    func enter(_ request: AgentUsageHoverRequest) {
        pendingTask?.cancel()
        currentRequest = request

        let delay = delay
        let providerID = request.providerID
        pendingTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }

            guard !Task.isCancelled,
                  let self,
                  let currentRequest,
                  currentRequest.providerID == providerID
            else { return }

            pendingTask = nil
            present(currentRequest)
            presentedProviderID = currentRequest.providerID
        }
    }

    func update(providerID: String, rect: CGRect) {
        guard let currentRequest,
              currentRequest.providerID == providerID
        else { return }

        self.currentRequest = AgentUsageHoverRequest(
            providerID: providerID,
            rect: rect,
            presentation: currentRequest.presentation
        )
    }

    func exit(providerID: String) {
        guard currentRequest?.providerID == providerID else { return }
        pendingTask?.cancel()
        pendingTask = nil
        currentRequest = nil
        if let presentedProviderID {
            self.presentedProviderID = nil
            dismiss(presentedProviderID)
        }
    }
}

final class AgentUsageHoverPanel: NSPanel {
    private static let screenMargin: CGFloat = 20

    @MainActor
    private static var visiblePanel: AgentUsageHoverPanel?
    @MainActor
    private static var visibleID: String?
    @MainActor
    private static var visibleAnchor: CGRect?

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
        let hostingView = VibrancyHostingView(
            rootView: AgentUsageHoverPanelContent(content: content())
        )
        let contentSize = hostingView.fittingSize
        let panel = visiblePanel ?? makePanel()

        panel.contentView = hostingView
        visiblePanel = panel
        visibleID = id
        visibleAnchor = rect
        guard updateLayout(id: id, contentSize: contentSize) != nil else {
            hide(id: id)
            return
        }
        panel.orderFrontRegardless()
    }

    @MainActor
    static func updateLayout(id: String, contentSize: CGSize) -> CGRect? {
        guard visibleID == id,
              let panel = visiblePanel,
              let anchor = visibleAnchor,
              let screen = screen(for: anchor)
        else { return nil }

        let origin = PopupGeometry.clampedOrigin(
            anchor: anchor,
            content: contentSize,
            screen: screen.frame,
            margin: screenMargin
        )
        let frame = CGRect(origin: origin, size: contentSize)
        if panel.frame != frame {
            panel.setFrame(frame, display: panel.isVisible)
        }
        return frame
    }

    @MainActor
    static func updateAnchor(id: String, rect: CGRect) -> CGRect? {
        guard visibleID == id,
              let panel = visiblePanel,
              panel.isVisible
        else { return nil }

        visibleAnchor = rect
        return updateLayout(id: id, contentSize: panel.frame.size)
    }

    @MainActor
    static func visibleFrame(id: String) -> CGRect? {
        guard visibleID == id,
              let panel = visiblePanel,
              panel.isVisible
        else { return nil }
        return panel.frame
    }

    @MainActor
    static func requestLayout(id: String) {
        guard visibleID == id else { return }
        DispatchQueue.main.async {
            guard visibleID == id,
                  let contentView = visiblePanel?.contentView
            else { return }

            contentView.layoutSubtreeIfNeeded()
            _ = updateLayout(id: id, contentSize: contentView.fittingSize)
        }
    }

    @MainActor
    static func hide(id: String) {
        guard visibleID == id else { return }
        visiblePanel?.orderOut(nil)
        visiblePanel?.contentView = nil
        visiblePanel = nil
        visibleID = nil
        visibleAnchor = nil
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
