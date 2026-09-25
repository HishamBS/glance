import Foundation
import SwiftUI

/// A usage source, declared entirely in TOML.
///
/// This is the single place a provider is defined. Adding Codex, MiniMax or
/// anything else is a `[[providers]]` block plus a command that prints the
/// shared snapshot contract -- no Swift change, no rebuild. The widget knows
/// nothing about any specific vendor.
///
/// The command must print one version-2 `AgentUsageSnapshot` JSON object on
/// stdout. Provider-specific authentication and payloads stay behind that
/// adapter boundary; Glance only understands the shared snapshot contract.
struct AgentUsageProvider: Identifiable, Equatable {
    let key: String
    let label: String
    let symbol: String
    /// Path to a logo image. Vendor marks are not SF Symbols, so a provider
    /// points at its own file; `symbol` stays the fallback when it is absent
    /// or unreadable.
    let image: String?
    /// Short overlay, e.g. "P" / "W", for telling two accounts of the same
    /// vendor apart at a glance.
    let badge: String?
    /// Badge colours are deliberately NOT the provider tint: the badge sits
    /// over the logo, and tinting it the same colour makes the letter vanish
    /// into the artwork. White disc, yellow letter reads at any size.
    let badgeColor: Color
    let badgeTextColor: Color
    let tint: Color
    let command: String
    let enabled: Bool
    /// Shown in the bar. Unpinned providers still poll and still appear in
    /// the popup -- the bar is for the few you watch, the popup for the rest.
    let pinned: Bool

    var id: String { key }

    /// Decodes one `[[providers]]` table. `key` and `command` are the only
    /// required fields -- a provider that cannot be identified or run is not
    /// a provider, and silently dropping it would hide a config typo.
    init?(_ table: ConfigData) {
        guard let key = table["key"]?.stringValue, !key.isEmpty,
              let command = table["command"]?.stringValue, !command.isEmpty
        else { return nil }

        self.key = key
        self.command = command
        self.label = table["label"]?.stringValue ?? key.capitalized
        self.symbol = table["symbol"]?.stringValue ?? "gauge.with.needle"
        self.image = (table["image"]?.stringValue).map {
            ($0 as NSString).expandingTildeInPath
        }
        self.badge = table["badge"]?.stringValue
        self.badgeColor = Color(hex: table["badge-color"]?.stringValue) ?? .white
        self.badgeTextColor = Color(hex: table["badge-text-color"]?.stringValue) ?? Color(hex: "#f5c542")!
        self.tint = Color(hex: table["color"]?.stringValue) ?? .icon
        self.enabled = table["enabled"]?.boolValue ?? true
        self.pinned = table["pinned"]?.boolValue ?? true
    }

    /// Every provider declared in this widget's config, in declared order.
    static func all(from config: ConfigData) -> [AgentUsageProvider] {
        (config["providers"]?.arrayValue ?? [])
            .compactMap { $0.dictionaryValue }
            .compactMap(AgentUsageProvider.init)
            .filter(\.enabled)
    }

    /// The subset drawn in the bar.
    static func pinned(from config: ConfigData) -> [AgentUsageProvider] {
        all(from: config).filter(\.pinned)
    }
}

extension Color {
    /// `#rrggbb` / `#rrggbbaa`, so a provider's tint is declared in TOML
    /// alongside the rest of its identity.
    init?(hex: String?) {
        guard var s = hex?.trimmingCharacters(in: .whitespaces) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else { return nil }
        let hasAlpha = s.count == 8
        let r = Double((v >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let g = Double((v >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let b = Double((v >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let a = hasAlpha ? Double(v & 0xFF) / 255 : 1
        self = Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}
