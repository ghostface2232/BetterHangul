import Foundation

/// Carries settings over from PriType, which this app was called through 2.10.
///
/// The rename gave the app a new bundle id, and with it a new, empty preferences
/// domain. The setting keys themselves kept their `com.pritype.` names, so
/// carrying them over is a copy.
public enum PriTypePreferencesMigration {

    /// The domain PriType wrote its settings to.
    static let priTypeSuiteName = "com.pritype.inputmethod.v2"

    private static let settingPrefix = "com.pritype."

    /// Copy PriType's settings into this app's domain, if it has none yet.
    ///
    /// Call before anything reads configuration. PriType's domain is left as it
    /// is, so a user who goes back to PriType finds their settings there.
    /// - Returns: how many settings were copied.
    @discardableResult
    public static func migrateIfNeeded() -> Int {
        guard let ownDomain = Bundle.main.bundleIdentifier else { return 0 }
        let defaults = UserDefaults.standard
        let settings = settingsToCarryOver(
            from: defaults.persistentDomain(forName: priTypeSuiteName),
            into: defaults.persistentDomain(forName: ownDomain)
        )
        for (key, value) in settings {
            defaults.set(value, forKey: key)
        }
        if !settings.isEmpty {
            DebugLogger.log("PriTypePreferencesMigration: copied \(settings.count) setting(s) from \(priTypeSuiteName)")
        }
        return settings.count
    }

    /// The settings to copy: none once this app has stored any of its own, so a
    /// later launch never puts an older PriType value back.
    ///
    /// Only setting keys are taken. The rest of PriType's domain is AppKit's
    /// (window frames and the like) and belongs to that app.
    static func settingsToCarryOver(from legacy: [String: Any]?,
                                    into current: [String: Any]?) -> [String: Any] {
        if current?.keys.contains(where: { $0.hasPrefix(settingPrefix) }) == true {
            return [:]
        }
        return (legacy ?? [:]).filter { $0.key.hasPrefix(settingPrefix) }
    }
}
