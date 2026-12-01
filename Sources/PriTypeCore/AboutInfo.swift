import Cocoa

/// Centralized About information for PriType
///
/// This structure provides all application metadata and about dialog functionality
/// in a single location to prevent code duplication across different UI components.
///
/// All user-visible strings are now sourced from `L10n` for internationalization.
public struct AboutInfo: Sendable {
    
    // MARK: - App Metadata
    
    /// Application display name
    public static var appName: String { L10n.app.name }
    
    /// Current version string (read from Info.plist, fallback to hardcoded)
    public static let version: String = {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0.0"
    }()

    /// Current release channel (stable/beta), read from Info.plist when present.
    public static let releaseChannel: ReleaseChannel = {
        ReleaseChannel.detect(
            plistValue: Bundle.main.object(forInfoDictionaryKey: "PriTypeReleaseChannel") as? String,
            version: version
        )
    }()

    /// User-visible version label including the release channel.
    public static var displayVersion: String {
        "\(version) (\(releaseChannel.displayName))"
    }
    
    /// GitHub repository that publishes BetterHangul releases (`owner/name`).
    ///
    /// Update checks and the "latest release" link both read this, so a fork
    /// only has to change it here. It was `ghostface2232/PriType-Swift` through
    /// 2.10; installed builds still ask that name and GitHub redirects them.
    public static let repository = "ghostface2232/BetterHangul"

    /// Page of the newest stable release on GitHub.
    public static var latestReleaseURL: URL {
        URL(string: "https://github.com/\(repository)/releases/latest")!
    }

    /// Copyright notice (localized)
    public static var copyright: String { L10n.app.copyright }
    
    /// Full description for about dialog (localized)
    public static var description: String { L10n.about.description }
    
    // MARK: - About Dialog
    
    /// Shows the standard About panel. Main thread only.
    ///
    /// Not a modal alert: this process is the input method, and a modal run loop
    /// on its main thread holds back IMK's key delivery to every app until the
    /// alert is closed. An accessory app is also not active when its input-menu
    /// item is chosen, so the panel would open behind the frontmost window.
    @MainActor
    public static func showAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: appName,
            .applicationVersion: displayVersion,
            // Otherwise the panel appends CFBundleVersion after the channel label.
            .version: "",
            .credits: NSAttributedString(string: "\(description)\n\n\(copyright)", attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: centered
            ])
        ])
    }
}
