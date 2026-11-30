import CoreGraphics
import Foundation

/// When a toggle key that is a lone modifier (right ⌘, right Option, …) switches
/// the input mode. Ordinary keys and combinations always switch on key down.
public enum ToggleTrigger: String, Sendable, CaseIterable {
    /// Switch the moment the key goes down. The key is swallowed, so it no longer
    /// works as a modifier: right ⌘ + C types "c" instead of copying.
    case press
    /// Switch when the key is released without any other key or a click in
    /// between. Held with another key, it stays an ordinary modifier (right ⌘ + C
    /// copies), at the cost of switching on release instead of press.
    case tapAlone
}

/// Tells a lone tap of a modifier from its use in a shortcut. Shared by the
/// CGEventTap and IOKit monitors so both apply the same rule.
struct ModifierTapDetector {
    /// Held longer than this, the press is a hesitation rather than a tap: the
    /// user reached for a shortcut and let go. Karabiner-Elements' `to_if_alone`
    /// uses the same default, which is what most users of this setting came from.
    static let maxHold: TimeInterval = 1.0

    private var pressedAt: TimeInterval?

    var isPending: Bool { pressedAt != nil }

    mutating func press(at time: TimeInterval) {
        pressedAt = time
    }

    /// Another key or a click happened while the modifier was down.
    mutating func interrupt() {
        pressedAt = nil
    }

    /// Whether this release completes a tap. Ends the press either way.
    mutating func release(at time: TimeInterval) -> Bool {
        defer { pressedAt = nil }
        guard let pressedAt else { return false }
        return time - pressedAt <= Self.maxHold
    }
}

/// Lone taps of the modifiers a remote-desktop host posts.
///
/// Parsec's macOS host posts every modifier as a flagsChanged event with key
/// code 0 and the shared bits alone (⌘ 0x100000, ⌥ 0x80000, …), verified on a
/// device: nothing says which key changed, let alone its side, so Left Alt and
/// the 한/영 key of a Windows client are the same ⌥. Only the bit that changed
/// says which modifier it was. Such an event cannot be swallowed — it may start
/// a shortcut — so a remote modifier acts on release, when nothing else was
/// pressed while it was down.
struct RemoteModifierTap {
    private static let sharedBits: UInt64 = CGEventFlags.maskCommand.rawValue
        | CGEventFlags.maskAlternate.rawValue | CGEventFlags.maskControl.rawValue
        | CGEventFlags.maskShift.rawValue
    /// The left and right device bits of every modifier (IOLLEvent.h).
    private static let sideBits: UInt64 = 0x7F | 0x2000

    /// Shared bits down, as of the last remote event.
    private var held: UInt64 = 0
    /// The bit pressed alone, while its press can still be a tap.
    private var lone: UInt64 = 0
    private var detector = ModifierTapDetector()

    /// Whether a flagsChanged event is a remote host's: hardware reports a
    /// modifier change with that modifier's own key code and its side bit.
    static func isRemote(keyCode: Int64, flags: UInt64) -> Bool {
        // 57 is Caps Lock and 63 Fn: modifier keys without side bits.
        ModifierKeyState.mask(for: keyCode) == 0 && keyCode != 57 && keyCode != 63
            && flags & sideBits == 0
    }

    /// Follow a remote flagsChanged event. Returns the shared bit of a modifier
    /// tapped alone, on its release.
    mutating func observe(flags: UInt64, isRepeat: Bool = false, at time: TimeInterval) -> UInt64? {
        let now = flags & Self.sharedBits
        let pressed = now & ~held
        let released = held & ~now
        held = now
        // A repeat of a key held since before `reset()` shows it down for the
        // first time; that press was the app's, so it starts no tap.
        if isRepeat {
            if pressed != 0 { interrupt() }
            return nil
        }
        if pressed != 0 {
            // A tap starts only with nothing else held.
            if now == pressed && pressed.nonzeroBitCount == 1 {
                lone = pressed
                detector.press(at: time)
            } else {
                interrupt()
            }
            return nil
        }
        // A repeat of a held key changes nothing.
        guard released != 0 else { return nil }
        let tapped = released == lone && now == 0 && detector.release(at: time)
        interrupt()
        return tapped ? released : nil
    }

    /// Another key or a click happened while the modifier was down.
    mutating func interrupt() {
        lone = 0
        detector.interrupt()
    }

    /// Forget everything, as when the monitor stops.
    mutating func reset() {
        held = 0
        interrupt()
    }
}
