import AppKit

// The app installed in /Applications. The input method has to live in
// /Library/Input Methods, where nobody looks for an app, so this one only opens
// the input method's settings window and quits.
//
// Opening the input method is enough: a running one is sent a reopen, which
// shows its settings (`applicationShouldHandleReopen`). One that is not running
// is launched with `showSettingsArgument` and shows them once it has started.

/// The input method's bundle id (`Info.plist`).
let inputMethodBundleID = "io.github.ghostface2232.inputmethod.BetterHangul"
/// Mirrors `AppDelegate.showSettingsArgument` in the input method.
let showSettingsArgument = "--show-settings"

let app = NSApplication.shared

@MainActor
func fail(_ detail: String?) -> Never {
    let korean = Locale.preferredLanguages.first?.hasPrefix("ko") == true
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = korean
        ? "BetterHangul 설정을 열 수 없습니다"
        : "Can’t open BetterHangul Settings"
    alert.informativeText = detail ?? (korean
        ? "입력기가 설치되어 있지 않습니다. BetterHangul을 다시 설치해 주세요."
        : "The input method is not installed. Please reinstall BetterHangul.")
    NSApp.activate()
    alert.runModal()
    exit(1)
}

guard let inputMethodURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: inputMethodBundleID) else {
    fail(nil)
}

let configuration = NSWorkspace.OpenConfiguration()
configuration.arguments = [showSettingsArgument]
NSWorkspace.shared.openApplication(at: inputMethodURL, configuration: configuration) { _, error in
    DispatchQueue.main.async {
        if let error { fail(error.localizedDescription) }
        exit(0)
    }
}

app.run()
