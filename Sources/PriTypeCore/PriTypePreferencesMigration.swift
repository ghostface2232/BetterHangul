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

    /// Written once every setting has been copied. Until then, a launch that
    /// finds some of them already here (a first launch cut short) copies the rest.
    static let completedKey = "com.pritype.migratedFromPriType"

    /// Copy PriType's settings into this app's domain, once.
    ///
    /// Call before anything reads configuration. PriType's domain is left as it
    /// is, so a user who goes back to PriType finds their settings there.
    /// - Returns: how many settings were copied.
    @discardableResult
    public static func migrateIfNeeded() -> Int {
        guard let ownDomain = Bundle.main.bundleIdentifier else { return 0 }
        let defaults = UserDefaults.standard
        let current = defaults.persistentDomain(forName: ownDomain)
        guard current?[completedKey] == nil else { return 0 }

        let settings = settingsToCarryOver(
            from: defaults.persistentDomain(forName: priTypeSuiteName),
            into: current
        )
        for (key, value) in settings {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: completedKey)
        if !settings.isEmpty {
            DebugLogger.log("PriTypePreferencesMigration: copied \(settings.count) setting(s) from \(priTypeSuiteName)")
        }
        return settings.count
    }

    /// PriType's settings this domain does not have yet.
    ///
    /// Only setting keys are taken. The rest of PriType's domain is AppKit's
    /// (window frames and the like) and belongs to that app. A value already
    /// here is never replaced: it is either this app's own or an earlier copy.
    static func settingsToCarryOver(from legacy: [String: Any]?,
                                    into current: [String: Any]?) -> [String: Any] {
        (legacy ?? [:]).filter { key, _ in
            key.hasPrefix(settingPrefix) && key != completedKey && current?[key] == nil
        }
    }
}
