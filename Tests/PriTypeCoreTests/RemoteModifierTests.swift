import CoreGraphics
import Foundation
import Testing
@testable import PriTypeCore

/// Modifiers as Parsec's macOS host posts them, recorded on a device from a
/// Windows client: flagsChanged with key code 0 and the shared bit alone,
/// 0x80000 for either Alt, 0x100000 for either Ctrl (Ctrl↔Cmd swap on). The
/// 한/영 key itself never arrives: Parsec drops it on the Windows side.
@Suite("Modifiers posted by a remote-desktop host with key code 0")
struct RemoteModifierTests {
    private final class Actions: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        func record(_ value: String) { lock.withLock { values.append(value) } }
        var snapshot: [String] { lock.withLock { values } }
    }

    private static let command: UInt64 = CGEventFlags.maskCommand.rawValue
    private static let option: UInt64 = CGEventFlags.maskAlternate.rawValue

    private func makeTap() -> (RightCommandSuppressor, Actions) {
        let tap = RightCommandSuppressor()
        let actions = Actions()
        tap.onToggle = { _ in actions.record("toggle") }
        tap.onHanjaLookup = { _ in actions.record("hanja") }
        return (tap, actions)
    }

    /// A modifier change as the host posts it, `at` seconds of uptime.
    private func remote(_ flags: UInt64, at time: TimeInterval = 1) throws -> CGEvent {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        event.type = .flagsChanged
        event.flags = CGEventFlags(rawValue: flags)
        event.timestamp = CGEventTimestamp(time * 1_000_000_000)
        return event
    }

    private func key(_ keyCode: CGKeyCode, flags: UInt64) throws -> CGEvent {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true))
        event.flags = CGEventFlags(rawValue: flags)
        return event
    }

    /// Whether the tap swallowed the event.
    private func send(_ tap: RightCommandSuppressor, _ type: CGEventType, _ event: CGEvent,
                      toggle: KeyBinding = .defaultToggle, hanjaEnabled: Bool = true,
                      trigger: ToggleTrigger = .press, excluded: Bool = false) -> Bool {
        tap.handleEvent(type: type, event: event, toggle: toggle, hanja: .defaultHanja,
                        toggleEnabled: true, hanjaEnabled: hanjaEnabled, trigger: trigger,
                        excludedOverride: excluded) == nil
    }

    @Test("Only a modifier change without a modifier's key code or side bit is remote")
    func recognition() {
        #expect(RemoteModifierTap.isRemote(keyCode: 0, flags: Self.command))
        #expect(RemoteModifierTap.isRemote(keyCode: 0, flags: 0))
        #expect(!RemoteModifierTap.isRemote(keyCode: 54, flags: Self.command | 0x10), "hardware Right ⌘")
        #expect(!RemoteModifierTap.isRemote(keyCode: 54, flags: Self.command), "a modifier's own key code")
        #expect(!RemoteModifierTap.isRemote(keyCode: 0, flags: Self.command | 0x08), "a side bit")
        #expect(!RemoteModifierTap.isRemote(keyCode: 57, flags: CGEventFlags.maskAlphaShift.rawValue), "Caps Lock")
        #expect(!RemoteModifierTap.isRemote(keyCode: 63, flags: CGEventFlags.maskSecondaryFn.rawValue), "Fn")
    }

    @Test("A remote ⌘ tapped alone toggles on release, and both edges reach the app",
          arguments: [ToggleTrigger.press, .tapAlone])
    func commandToggles(trigger: ToggleTrigger) throws {
        let (tap, actions) = makeTap()
        #expect(!send(tap, .flagsChanged, try remote(Self.command), trigger: trigger))
        #expect(actions.snapshot.isEmpty, "a press may still start a shortcut")
        #expect(!send(tap, .flagsChanged, try remote(0, at: 1.1), trigger: trigger))
        #expect(actions.snapshot == ["toggle"])
    }

    @Test("A remote ⌥ (either Alt) tapped alone opens the Hanja candidates by default")
    func optionLooksUpHanja() throws {
        let (tap, actions) = makeTap()
        #expect(!send(tap, .flagsChanged, try remote(Self.option)))
        #expect(!send(tap, .flagsChanged, try remote(0, at: 1.1)))
        #expect(actions.snapshot == ["hanja"])
    }

    @Test("A remote ⌥ toggles when the toggle key is an Option key")
    func bindingDecides() throws {
        let (tap, actions) = makeTap()
        let rightOption = KeyBinding(keyCode: 61, modifiers: 0, displayName: "")
        _ = send(tap, .flagsChanged, try remote(Self.option), toggle: rightOption, hanjaEnabled: false)
        _ = send(tap, .flagsChanged, try remote(0, at: 1.1), toggle: rightOption, hanjaEnabled: false)
        #expect(actions.snapshot == ["toggle"])

        // Left ⌘ as the toggle key: the remote ⌘ has no side either way.
        let leftCommand = KeyBinding(keyCode: 55, modifiers: 0, displayName: "")
        _ = send(tap, .flagsChanged, try remote(Self.command, at: 2), toggle: leftCommand)
        _ = send(tap, .flagsChanged, try remote(0, at: 2.1), toggle: leftCommand)
        #expect(actions.snapshot == ["toggle", "toggle"])
    }

    @Test("A shortcut with a remote ⌘ is not a tap")
    func shortcutIsNoTap() throws {
        let (tap, actions) = makeTap()
        _ = send(tap, .flagsChanged, try remote(Self.command))
        let copy = try key(8, flags: Self.command)
        #expect(!send(tap, .keyDown, copy))
        #expect(copy.flags.contains(.maskCommand), "⌘C stays ⌘C")
        _ = send(tap, .flagsChanged, try remote(0, at: 1.1))
        #expect(actions.snapshot.isEmpty)
    }

    @Test("Two remote modifiers together are not a tap of either")
    func chordOfModifiers() throws {
        let (tap, actions) = makeTap()
        _ = send(tap, .flagsChanged, try remote(Self.command))
        _ = send(tap, .flagsChanged, try remote(Self.command | Self.option))
        _ = send(tap, .flagsChanged, try remote(Self.command))
        _ = send(tap, .flagsChanged, try remote(0, at: 1.1))
        #expect(actions.snapshot.isEmpty)
    }

    @Test("A remote modifier held past the tap limit is a hesitation")
    func heldTooLong() throws {
        let (tap, actions) = makeTap()
        _ = send(tap, .flagsChanged, try remote(Self.command, at: 1))
        _ = send(tap, .flagsChanged, try remote(0, at: 1 + ModifierTapDetector.maxHold + 0.1))
        #expect(actions.snapshot.isEmpty)
    }

    @Test("A held remote modifier's repeated event does not end the tap")
    func repeatKeepsTheTap() throws {
        let (tap, actions) = makeTap()
        _ = send(tap, .flagsChanged, try remote(Self.command))
        let again = try remote(Self.command, at: 1.05)
        again.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        _ = send(tap, .flagsChanged, again)
        _ = send(tap, .flagsChanged, try remote(0, at: 1.1))
        #expect(actions.snapshot == ["toggle"])
    }

    @Test("A repeat of a remote modifier held since before the tap started is no tap")
    func repeatOfUnseenPress() throws {
        let (tap, actions) = makeTap()
        let held = try remote(Self.command)
        held.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        _ = send(tap, .flagsChanged, held)
        _ = send(tap, .flagsChanged, try remote(0, at: 1.1))
        #expect(actions.snapshot.isEmpty)
    }

    @Test("A remote tap in an excluded app is the app's")
    func excludedApp() throws {
        let (tap, actions) = makeTap()
        #expect(!send(tap, .flagsChanged, try remote(Self.command), excluded: true))
        #expect(!send(tap, .flagsChanged, try remote(0, at: 1.1), excluded: true))
        #expect(actions.snapshot.isEmpty)
    }

    @Test("A hardware Right ⌘ still toggles on press and is swallowed")
    func hardwareUnchanged() throws {
        let (tap, actions) = makeTap()
        let press = try key(54, flags: Self.command | 0x10)
        #expect(send(tap, .flagsChanged, press))
        #expect(actions.snapshot == ["toggle"])
    }

    @Test("The かな key, a Windows 한/영 over Chrome Remote Desktop, toggles whatever the binding")
    func kanaToggles() throws {
        let (tap, actions) = makeTap()
        // Chrome Remote Desktop marks its events non-coalesced and nothing else.
        let posted: UInt64 = 0x2000_0000
        #expect(send(tap, .keyDown, try key(104, flags: posted)), "swallowed")
        #expect(actions.snapshot == ["toggle"])

        let held = try key(104, flags: posted)
        held.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(send(tap, .keyDown, held), "a repeat is swallowed")
        #expect(actions.snapshot == ["toggle"], "but does not toggle again")

        #expect(!send(tap, .keyDown, try key(104, flags: posted | Self.command)), "⌘かな is the app's")
        #expect(!send(tap, .keyDown, try key(104, flags: posted), excluded: true))
        #expect(actions.snapshot == ["toggle"])
    }
}
