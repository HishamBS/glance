import AppKit
import SwiftUI

/// Two stacked rows per provider -- session over week -- so the pair reads as
/// one unit at a glance, which a single-line script widget cannot do.
struct AgentUsageWidget: View {
    @EnvironmentObject var configProvider: ConfigProvider
    var config: ConfigData { configProvider.config }

    @StateObject private var viewModel = AgentUsageViewModel()
    @ObservedObject private var pins = AgentUsagePinStore.shared
    @State private var rect: CGRect = CGRect()
    @State private var providerScreenRects: [String: CGRect] = [:]
    @State private var hoveredProviderID: String?
    @State private var hoverController: AgentUsageHoverController?

    /// Everything declared -- polled, and listed in the popup.
    private var providers: [AgentUsageProvider] { AgentUsageProvider.all(from: config) }
    /// The subset drawn in the bar, after any popup toggles.
    private var pinned: [AgentUsageProvider] { providers.filter(pins.isPinned) }
    private var interval: TimeInterval { TimeInterval(config["interval"]?.intValue ?? 60) }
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
    private var statusWidth: CGFloat { fontSize * 3.8 }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(pinned) { provider in
                row(
                    provider,
                    state: viewModel.states[provider.key] ?? AgentUsageRuntimeState()
                )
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
            dismissHover()
            MenuBarPopup.show(rect: rect, id: "agentusage") {
                AgentUsagePopup(providers: providers, viewModel: viewModel, bands: bands)
            }
        }
        .onAppear {
            configureHoverController()
            viewModel.configure(providers: providers, interval: interval)
        }
        .onDisappear {
            dismissHover()
            hoverController = nil
        }
        .onChange(of: providers) { _, new in
            dismissHover()
            viewModel.configure(providers: new, interval: interval)
        }
    }

    private func row(
        _ provider: AgentUsageProvider,
        state: AgentUsageRuntimeState
    ) -> some View {
        let presentation = AgentUsageProviderPresentation.make(
            state: state,
            now: Date(),
            timeZone: .autoupdatingCurrent,
            bands: bands
        )

        return HStack(spacing: 4) {
            ProviderMark(provider: provider, size: iconSize, badgeScale: badgeScale)

            VStack(alignment: .leading, spacing: 2) {
                AgentUsageWindowView(
                    presentation: presentation.fiveHour,
                    mode: .compact,
                    meterWidth: meterWidth,
                    meterHeight: meterHeight,
                    compactFontSize: fontSize - 2
                )
                AgentUsageWindowView(
                    presentation: presentation.sevenDay,
                    mode: .compact,
                    meterWidth: meterWidth,
                    meterHeight: meterHeight,
                    compactFontSize: fontSize - 2
                )
            }
            .fixedSize()

            Text(presentation.statusLabel ?? "")
                .font(.system(size: fontSize - 3, weight: .bold))
                .foregroundStyle(.foregroundOutside.opacity(0.9))
                .lineLimit(2)
                .minimumScaleFactor(0.75)
                .frame(width: statusWidth, alignment: .leading)
                .accessibilityHidden(presentation.statusLabel == nil)
        }
        .background(
            HoverScreenRectReader { screenRect in
                guard providerScreenRects[provider.key] != screenRect else {
                    return
                }
                providerScreenRects[provider.key] = screenRect
            }
        )
        .onHover { isHovering in
            handleHover(isHovering, provider: provider)
        }
        .help(providerHelp(provider, presentation: presentation))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(provider.label)
        .accessibilityValue(providerAccessibilityValue(presentation))
    }

    private func configureHoverController() {
        guard hoverController == nil else { return }
        let providerSource = configProvider
        let sharedViewModel = viewModel
        hoverController = AgentUsageHoverController(
            present: { request in
                guard let provider = AgentUsageProvider
                    .all(from: providerSource.config)
                    .first(where: { $0.key == request.providerID })
                else { return }

                AgentUsageHoverPanel.show(
                    rect: request.rect,
                    id: request.providerID
                ) {
                    AgentUsageHoverCard(
                        provider: provider,
                        viewModel: sharedViewModel,
                        configProvider: providerSource,
                        onPresentationChange: {
                            AgentUsageHoverPanel.requestLayout(id: request.providerID)
                        }
                    )
                }
            },
            dismiss: { providerID in
                AgentUsageHoverPanel.hide(id: providerID)
            }
        )
    }

    private func handleHover(
        _ isHovering: Bool,
        provider: AgentUsageProvider
    ) {
        guard isHovering else {
            hoverController?.exit(providerID: provider.key)
            if hoveredProviderID == provider.key {
                hoveredProviderID = nil
            }
            return
        }

        guard let screenRect = providerScreenRects[provider.key],
              let hoverController
        else {
            return
        }
        let presentation = AgentUsageProviderPresentation.make(
            state: viewModel.states[provider.key] ?? AgentUsageRuntimeState(),
            now: Date(),
            timeZone: .autoupdatingCurrent,
            bands: bands
        )
        hoveredProviderID = provider.key
        hoverController.enter(
            AgentUsageHoverRequest(
                providerID: provider.key,
                rect: screenRect,
                presentation: presentation
            )
        )
    }

    private func dismissHover() {
        guard let hoveredProviderID else { return }
        hoverController?.exit(providerID: hoveredProviderID)
        self.hoveredProviderID = nil
    }

    /// Thresholds classify used quota once in the presentation model. Views
    /// receive semantic bands and never repeat the percentage chain.
    private var bands: AgentUsageBands {
        AgentUsageBands(notice: noticeAt, warning: warnAt, critical: criticalAt)
    }

    private func providerHelp(
        _ provider: AgentUsageProvider,
        presentation: AgentUsageProviderPresentation
    ) -> String {
        [provider.label, presentation.statusLabel, presentation.reason]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private func providerAccessibilityValue(
        _ presentation: AgentUsageProviderPresentation
    ) -> String {
        var values = [
            "5h \(presentation.fiveHour.percentText)",
            "7d \(presentation.sevenDay.percentText)",
        ]
        if let statusLabel = presentation.statusLabel {
            values.insert(statusLabel, at: 0)
        }
        if let reason = presentation.reason {
            values.append(reason)
        }
        return values.joined(separator: ", ")
    }
}

private struct HoverScreenRectReader: NSViewRepresentable {
    let onChange: (CGRect) -> Void

    func makeNSView(context: Context) -> ScreenRectReportingView {
        ScreenRectReportingView(onChange: onChange)
    }

    func updateNSView(_ nsView: ScreenRectReportingView, context: Context) {
        nsView.onChange = onChange
        nsView.scheduleReport()
    }
}

@MainActor
final class ScreenRectReportingView: NSView {
    private static let owningWindowNotifications: [Notification.Name] = [
        NSWindow.didMoveNotification,
        NSWindow.didResizeNotification,
        NSWindow.didChangeScreenNotification,
    ]

    var onChange: (CGRect) -> Void

    private var lastReportedRect: CGRect?
    private var reportScheduled = false
    private var windowObservers: [NSObjectProtocol] = []

    init(onChange: @escaping (CGRect) -> Void) {
        self.onChange = onChange
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWindowObservers()
        if let window {
            let notificationCenter = NotificationCenter.default
            windowObservers = Self.owningWindowNotifications.map { name in
                notificationCenter.addObserver(
                    forName: name,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.scheduleReport()
                    }
                }
            }
        }
        scheduleReport()
    }

    override func layout() {
        super.layout()
        scheduleReport()
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        scheduleReport()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        scheduleReport()
    }

    func scheduleReport() {
        guard !reportScheduled else { return }
        reportScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            reportScheduled = false
            guard let rect = PopupGeometry.screenRect(for: self),
                  rect != lastReportedRect
            else { return }
            lastReportedRect = rect
            onChange(rect)
        }
    }

    private func removeWindowObservers() {
        let notificationCenter = NotificationCenter.default
        for observer in windowObservers {
            notificationCenter.removeObserver(observer)
        }
        windowObservers.removeAll()
    }

    deinit {
        let notificationCenter = NotificationCenter.default
        for observer in windowObservers {
            notificationCenter.removeObserver(observer)
        }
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
