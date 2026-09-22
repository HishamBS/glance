import Foundation
import SwiftUI

/// A usage source, declared entirely in TOML.
///
/// This is the single place a provider is defined. Adding Codex, MiniMax or
/// anything else is a `[[providers]]` block plus a script that prints the
/// contract below -- no Swift change, no rebuild. The widget knows nothing
/// about any specific vendor.
///
/// The script must print one JSON object on stdout:
///
///     {"session": 10, "week": 5,
///      "sessionResetsIn": "4h 56m", "weekResetsIn": "6d 1h",
///      "extra": {"label": "Extra Usage", "percent": 100, "detail": "0.00 / 22.00 USD"}}
///
/// `session` and `week` are percentages 0-100. Everything else is optional.
/// A script that fails, times out or prints nothing marks that provider
/// unavailable; it never takes the widget down with it.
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

/// One provider's reading. `nil` percentages mean "ran, but reported nothing",
/// which renders as a dash rather than a misleading zero.
struct AgentUsageReading: Equatable {
    var session: Int?
    var week: Int?
    var sessionResetsIn: String?
    var weekResetsIn: String?
    var extraLabel: String?
    var extraPercent: Int?
    var extraDetail: String?
    var failed: Bool = false

    static let unavailable = AgentUsageReading(failed: true)

    init(session: Int? = nil, week: Int? = nil, sessionResetsIn: String? = nil,
         weekResetsIn: String? = nil, extraLabel: String? = nil,
         extraPercent: Int? = nil, extraDetail: String? = nil, failed: Bool = false) {
        self.session = session; self.week = week
        self.sessionResetsIn = sessionResetsIn; self.weekResetsIn = weekResetsIn
        self.extraLabel = extraLabel; self.extraPercent = extraPercent
        self.extraDetail = extraDetail; self.failed = failed
    }

    /// Parses the provider contract. Anything malformed yields `.unavailable`
    /// rather than a partial reading, so a broken script cannot masquerade as
    /// low usage.
    init(json data: Data) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            self = .unavailable; return
        }
        func pct(_ v: Any?) -> Int? {
            guard let d = (v as? NSNumber)?.doubleValue, d >= 0, d <= 100 else { return nil }
            return Int(d.rounded())
        }
        let extra = root["extra"] as? [String: Any]
        self = AgentUsageReading(
            session: pct(root["session"]),
            week: pct(root["week"]),
            sessionResetsIn: root["sessionResetsIn"] as? String,
            weekResetsIn: root["weekResetsIn"] as? String,
            extraLabel: extra?["label"] as? String,
            extraPercent: pct(extra?["percent"]),
            extraDetail: extra?["detail"] as? String,
            failed: false
        )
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

/// The one place a percentage becomes a colour.
///
/// The bar meters and the popup rows both read from here. They each carried
/// their own copy before, and they disagreed: the bar went green-to-red on
/// the level while the popup still painted a healthy reading in the vendor's
/// own tint, so MiniMax reported 2% in pink.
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
