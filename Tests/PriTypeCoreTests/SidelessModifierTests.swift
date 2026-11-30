import CoreGraphics
import Foundation
import Testing
@testable import PriTypeCore

/// Keys posted by a process that creates the event with
/// `CGEventCreateKeyboardEvent` and then overwrites its flags with the shared
/// masks alone, so no event says which side of a modifier pair is down. Parsec's
/// macOS host goes further and posts key code 0 (`RemoteModifierTests`).
@Suite("Side-less modifier flags from posting processes")
struct SidelessModifierTests {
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

    /// A posted event: created for the key, flags overwritten.
    private func posted(_ keyCode: CGKeyCode, flags: UInt64, keyDown: Bool = true,
                        repeat isRepeat: Bool = false) throws -> CGEvent {
        let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: keyDown))
        event.flags = CGEventFlags(rawValue: flags)
        if isRepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        return event
    }

    private func send(_ tap: RightCommandSuppressor, _ type: CGEventType, _ event: CGEvent,
                      trigger: ToggleTrigger = .press) -> Bool {
        tap.handleEvent(type: type, event: event, toggle: .defaultToggle, hanja: .defaultHanja,
                        toggleEnabled: true, hanjaEnabled: true, trigger: trigger,
                        excludedOverride: false) == nil
    }

    @Test("CGEvent marks the side of a modifier, which overwriting the flags erases")
    func creationCarriesTheSideBit() throws {
        let created = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 54, keyDown: true))
        #expect(created.type == .flagsChanged)
        #expect(ModifierKeyState.isDown(54, flags: created.flags.rawValue))
        created.flags = CGEventFlags(rawValue: Self.command)
        #expect(!ModifierKeyState.isDown(54, flags: created.flags.rawValue))
        #expect(ModifierKeyState.isSideless(54, flags: created.flags.rawValue))
    }

    @Test("Right Command without its side bit toggles once per press, and the release is swallowed")
    func pressModeToggles() throws {
        let (tap, actions) = makeTap()
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command)), "the press is swallowed")
        #expect(actions.snapshot == ["toggle"])

        // A key typed with the toggle held loses the ⌘ the app never saw go down.
        let letter = try posted(8, flags: Self.command)
        #expect(!send(tap, .keyDown, letter))
        #expect(!letter.flags.contains(.maskCommand))

        #expect(send(tap, .flagsChanged, try posted(54, flags: 0, keyDown: false)), "the release is swallowed")
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command)))
        #expect(actions.snapshot == ["toggle", "toggle"])
    }

    @Test("A repeated down of a held toggle key neither toggles nor reads as its release")
    func repeatKeepsTheKeyDown() throws {
        let (tap, actions) = makeTap()
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command)))
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command, repeat: true)))
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command, repeat: true)))
        #expect(actions.snapshot == ["toggle"])
        #expect(send(tap, .flagsChanged, try posted(54, flags: 0, keyDown: false)))
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command)))
        #expect(actions.snapshot == ["toggle", "toggle"])
    }

    @Test("A repeat of a press the tap never saw is the app's, and so is its release")
    func repeatWithoutRecordedPress() throws {
        let (tap, actions) = makeTap()
        #expect(!send(tap, .flagsChanged, try posted(54, flags: Self.command, repeat: true)))
        #expect(!send(tap, .flagsChanged, try posted(54, flags: 0, keyDown: false)))
        #expect(actions.snapshot.isEmpty)
    }

    @Test("A held ⌘'s repeats do not ask for a shortcut commit")
    func repeatsDoNotCommit() throws {
        let (tap, _) = makeTap()
        let commits = Actions()
        tap.onCommandDown = { _ in commits.record("commit") }
        _ = send(tap, .flagsChanged, try posted(55, flags: Self.command))
        _ = send(tap, .flagsChanged, try posted(55, flags: Self.command, repeat: true))
        _ = send(tap, .flagsChanged, try posted(55, flags: Self.command, repeat: true))
        #expect(commits.snapshot == ["commit"])
    }

    @Test("Left Command held with the swallowed toggle key keeps its shortcut")
    func otherCommandKept() throws {
        let (tap, actions) = makeTap()
        #expect(!send(tap, .flagsChanged, try posted(55, flags: Self.command)), "left ⌘ is the app's")
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command)))
        let copy = try posted(8, flags: Self.command)
        #expect(!send(tap, .keyDown, copy))
        #expect(copy.flags.contains(.maskCommand), "⌘C, not c")
        #expect(actions.snapshot == ["toggle"])

        // Left ⌘ let go while the toggle key stays down: C loses ⌘ again.
        #expect(!send(tap, .flagsChanged, try posted(55, flags: Self.command, keyDown: false)))
        let letter = try posted(8, flags: Self.command)
        #expect(!send(tap, .keyDown, letter))
        #expect(!letter.flags.contains(.maskCommand))
    }

    @Test("Releasing Right Command while Left Command stays down is a release")
    func releaseWithOtherSideHeld() throws {
        let (tap, actions) = makeTap()
        #expect(!send(tap, .flagsChanged, try posted(55, flags: Self.command)), "left ⌘ is the app's")
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command)))
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command, keyDown: false)))
        #expect(send(tap, .flagsChanged, try posted(54, flags: Self.command)))
        #expect(actions.snapshot == ["toggle", "toggle"])
    }

    @Test("A lone tap toggles on release in tap mode, and a shortcut does not")
    func tapModeToggles() throws {
        let (tap, actions) = makeTap()
        #expect(!send(tap, .flagsChanged, try posted(54, flags: Self.command), trigger: .tapAlone))
        #expect(!send(tap, .flagsChanged, try posted(54, flags: 0, keyDown: false), trigger: .tapAlone))
        #expect(actions.snapshot == ["toggle"])

        #expect(!send(tap, .flagsChanged, try posted(54, flags: Self.command), trigger: .tapAlone))
        #expect(!send(tap, .keyDown, try posted(8, flags: Self.command), trigger: .tapAlone))
        #expect(!send(tap, .flagsChanged, try posted(54, flags: 0, keyDown: false), trigger: .tapAlone))
        #expect(actions.snapshot == ["toggle"], "⌘C is a shortcut, not a tap")
    }

    @Test("Right Option without its side bit opens the Hanja candidates")
    func hanjaKey() throws {
        let (tap, actions) = makeTap()
        #expect(send(tap, .flagsChanged, try posted(61, flags: Self.option)))
        #expect(send(tap, .flagsChanged, try posted(61, flags: 0, keyDown: false)))
        #expect(actions.snapshot == ["hanja"])
    }

    @Test("Hardware flags keep their side: Left Command is never taken for the right one")
    func hardwareFlagsUnchanged() throws {
        let (tap, actions) = makeTap()
        let left = CGEventFlags.maskCommand.rawValue | ModifierKeyState.mask(for: 55)
        #expect(!send(tap, .flagsChanged, try posted(55, flags: left)))
        let shortcut = try posted(8, flags: left)
        #expect(!send(tap, .keyDown, shortcut))
        #expect(shortcut.flags.contains(.maskCommand))
        #expect(actions.snapshot.isEmpty)
    }

    @Test("A side-less modifier can be recorded as the toggle key")
    func recording() {
        var state = KeyRecordingState()
        #expect(state.consume(keyCode: 54, flags: Self.command, isModifierChange: true) == nil)
        #expect(state.consume(keyCode: 54, flags: 0, isModifierChange: true)
                == KeyRecordingState.RecordedKey(keyCode: 54, modifiers: 0))
    }

    @Test("A held side-less modifier's repeats do not end a combination being recorded")
    func recordingThroughRepeats() {
        var state = KeyRecordingState()
        #expect(state.consume(keyCode: 55, flags: Self.command, isModifierChange: true) == nil)
        #expect(state.consume(keyCode: 55, flags: Self.command, isModifierChange: true, isRepeat: true) == nil)
        #expect(state.consume(keyCode: 49, flags: Self.command, isModifierChange: false)
                == KeyRecordingState.RecordedKey(keyCode: 49, modifiers: Self.command))
    }
}
