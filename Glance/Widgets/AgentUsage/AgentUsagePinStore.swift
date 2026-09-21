import Foundation
import SwiftUI

/// Which providers are pinned to the bar, toggled from the popup.
///
/// The TOML `pinned` value is the default; a toggle overrides it and persists
/// in UserDefaults. Writing back to the config file was the alternative and is
/// worse: the file is hand-edited and live-reloaded, so a background rewrite
/// would race the editor and could clobber a comment or an unsaved change.
/// Defaults belong to the config, current preference belongs to the app.
final class AgentUsagePinStore: ObservableObject {
    static let shared = AgentUsagePinStore()

    private let key = "agentusage.pinned"
    @Published private var overrides: [String: Bool]

    private init() {
        overrides = UserDefaults.standard.dictionary(forKey: key) as? [String: Bool] ?? [:]
    }

    /// Effective state: an explicit toggle wins, otherwise the config default.
    func isPinned(_ provider: AgentUsageProvider) -> Bool {
        overrides[provider.key] ?? provider.pinned
    }

    func setPinned(_ provider: AgentUsageProvider, _ value: Bool) {
        if value == provider.pinned {
            // Back in step with the config -- drop the override so a later
            // edit to the TOML is honoured instead of being shadowed forever.
            overrides.removeValue(forKey: provider.key)
        } else {
            overrides[provider.key] = value
        }
        UserDefaults.standard.set(overrides, forKey: key)
    }

    func binding(for provider: AgentUsageProvider) -> Binding<Bool> {
        Binding(
            get: { [weak self] in self?.isPinned(provider) ?? provider.pinned },
            set: { [weak self] in self?.setPinned(provider, $0) }
        )
    }
}
