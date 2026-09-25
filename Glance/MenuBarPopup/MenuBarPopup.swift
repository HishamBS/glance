import SwiftUI

private var panel: NSPanel?

class HidingPanel: NSPanel, NSWindowDelegate {
    var hideTimer: Timer?

    override var canBecomeKey: Bool {
        return true
    }

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing bufferingType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect, styleMask: style, backing: bufferingType,
            defer: flag)
        self.delegate = self
    }

    func windowDidResignKey(_ notification: Notification) {
        NotificationCenter.default.post(name: .willHideWindow, object: nil)
        hideTimer = Timer.scheduledTimer(
            withTimeInterval: TimeInterval(
                Constants.menuBarPopupAnimationDurationInMilliseconds) / 1000.0,
            repeats: false
        ) { [weak self] _ in
            self?.orderOut(nil)
        }
    }
}

/// NSHostingView subclass that enables vibrancy for glass effects.
class VibrancyHostingView<Content: View>: NSHostingView<Content> {
    override var allowsVibrancy: Bool { true }
}

class MenuBarPopup {
    static var lastContentIdentifier: String? = nil

    /// The width the popup is currently laid out in. The horizontal clamp
    /// used to ask NSScreen.main for this, so it clamped against whichever
    /// display happened to be main rather than the one in front of you.
    private(set) static var containerWidth: CGFloat = 0

    /// The screen the pointer is on. A bar item was just clicked, so that is
    /// the display the popup belongs to -- and unlike NSScreen.main it is
    /// still right when the key window lives on another monitor.
    private static var activeScreen: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    /// The panel's frame for a given screen: that screen's own rect, its top
    /// edge dropped by the height of the bar the popup hangs from.
    ///
    /// The old frame took visibleFrame's SIZE and pinned it to (0, 0) -- the
    /// bottom-left of the desktop. visibleFrame is already short by the menu
    /// bar and the Dock, so anchoring it at the bottom pushed the top down by
    /// that much, and any size left over from a previous display turned
    /// straight into a vertical offset.
    private static func frame(on screen: NSScreen) -> NSRect {
        let bar = ConfigManager.shared.config.experimental.foreground.resolveHeight()
        let f = screen.frame
        let contentSize = NSSize(
            width: f.width,
            height: max(0, f.height - bar)
        )
        let barFrame = NSRect(
            x: f.minX,
            y: f.maxY - bar,
            width: f.width,
            height: bar
        )
        let origin = PopupGeometry.clampedOrigin(
            anchor: barFrame,
            content: contentSize,
            screen: f,
            margin: 0
        )
        return NSRect(origin: origin, size: contentSize)
    }

    /// Re-frame the panel for the display it is opening on, on every open.
    ///
    /// Nothing about the geometry is cached between opens, so a monitor that
    /// was not attached when the app launched needs no notification to be
    /// handled correctly -- which matters when the set of displays changes
    /// several times a day.
    private static func alignToActiveScreen() {
        guard let panel, let screen = activeScreen else { return }
        let target = frame(on: screen)
        containerWidth = target.width
        guard panel.frame != target else { return }
        panel.setFrame(target, display: panel.isVisible)
    }

    static func show<Content: View>(
        rect: CGRect, id: String, @ViewBuilder content: @escaping () -> Content
    ) {
        guard let panel = panel else { return }
        alignToActiveScreen()

        if panel.isKeyWindow, lastContentIdentifier == id {
            NotificationCenter.default.post(name: .willHideWindow, object: nil)
            let duration =
                Double(Constants.menuBarPopupAnimationDurationInMilliseconds)
                / 1000.0
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                panel.orderOut(nil)
                lastContentIdentifier = nil
            }
            return
        }

        let isContentChange =
            panel.isKeyWindow
            && (lastContentIdentifier != nil && lastContentIdentifier != id)
        lastContentIdentifier = id

        if let hidingPanel = panel as? HidingPanel {
            hidingPanel.hideTimer?.invalidate()
            hidingPanel.hideTimer = nil
        }

        if panel.isKeyWindow {
            NotificationCenter.default.post(
                name: .willChangeContent, object: nil)
            let baseDuration =
                Double(Constants.menuBarPopupAnimationDurationInMilliseconds)
                / 1000.0
            let duration = isContentChange ? baseDuration / 2 : baseDuration
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                panel.contentView = VibrancyHostingView(
                    rootView:
                        ZStack {
                            MenuBarPopupView {
                                content()
                            }
                            .position(x: rect.midX)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(UUID())
                )
                panel.makeKeyAndOrderFront(nil)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: .willShowWindow, object: nil)
                }
            }
        } else {
            panel.contentView = VibrancyHostingView(
                rootView:
                    ZStack {
                        MenuBarPopupView {
                            content()
                        }
                        .position(x: rect.midX)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            )
            panel.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .willShowWindow, object: nil)
            }
        }
    }

    static func setup() {
        guard let screen = activeScreen else { return }
        let panelFrame = frame(on: screen)
        containerWidth = panelFrame.width

        let newPanel = HidingPanel(
            contentRect: panelFrame,
            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        newPanel.level = NSWindow.Level(
            rawValue: Int(CGWindowLevelForKey(.floatingWindow)))
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.titlebarAppearsTransparent = true
        newPanel.titleVisibility = .hidden
        newPanel.collectionBehavior = [.canJoinAllSpaces]

        panel = newPanel
    }
}
