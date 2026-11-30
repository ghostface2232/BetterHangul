import CoreGraphics
import Foundation

/// One-way recovery policy for repeated CGEventTap disable events.
///
/// Before the threshold, CGEventTap remains the sole owner and is re-enabled. At the
/// threshold, ownership is handed to IOKit exactly once. Later disable notifications
/// from an already-stopped tap are ignored, so they cannot start duplicate fallbacks.
enum EventTapRecoveryAction: Equatable {
    case reenable(attempt: Int)
    case handoffToIOKit
    case ignore
}

struct EventTapFailureTracker {
    private(set) var disableCount = 0
    private(set) var hasHandedOff = false
    private var lastDisableTime: CFAbsoluteTime = 0

    let maxRetries: Int
    let stableResetInterval: CFAbsoluteTime

    init(maxRetries: Int = 3, stableResetInterval: CFAbsoluteTime = 60) {
        precondition(maxRetries > 0)
        self.maxRetries = maxRetries
        self.stableResetInterval = stableResetInterval
    }

    mutating func recordDisable(at time: CFAbsoluteTime) -> EventTapRecoveryAction {
        guard !hasHandedOff else { return .ignore }

        if time - lastDisableTime > stableResetInterval {
            disableCount = 0
        }
        lastDisableTime = time
        disableCount += 1

        if disableCount >= maxRetries {
            hasHandedOff = true
            return .handoffToIOKit
        }
        return .reenable(attempt: disableCount)
    }

    mutating func reset() {
        disableCount = 0
        hasHandedOff = false
        lastDisableTime = 0
    }
}

/// Device-specific masks from IOKit hidsystem/IOLLEvent.h. Aggregate Command
/// cannot distinguish releasing Right Command while Left Command stays down.
enum ModifierKeyState {
    static func mask(for key: Int64) -> UInt64 {
        switch key {
        case 54: return 0x10
        case 55: return 0x08
        case 61: return 0x40
        case 58: return 0x20
        case 62: return 0x2000
        case 59: return 0x01
        case 56: return 0x02
        case 60: return 0x04
        default: return 0
        }
    }

    static func isDown(_ key: Int64, flags: UInt64) -> Bool {
        flags & mask(for: key) != 0
    }

    /// The side-less bit of `key`'s modifier, shared by its left and right keys.
    static func sharedMask(for key: Int64) -> UInt64 {
        switch key {
        case 54, 55: return CGEventFlags.maskCommand.rawValue
        case 58, 61: return CGEventFlags.maskAlternate.rawValue
        case 59, 62: return CGEventFlags.maskControl.rawValue
        case 56, 60: return CGEventFlags.maskShift.rawValue
        default: return 0
        }
    }

    /// Whether `flags` say nothing about which side of `key`'s pair is down.
    ///
    /// Hardware events always carry the side bits. Events another process posts
    /// need not: one that overwrites the flags with `CGEventSetFlags` and the
    /// shared masks alone (⌘ is 0x100000) leaves no right-hand bit on a Right ⌘.
    /// Parsec's macOS host also drops the key code (`RemoteModifierTap`).
    static func isSideless(_ key: Int64, flags: UInt64) -> Bool {
        flags & (mask(for: key) | mask(for: opposite(key))) == 0
    }

    /// Whether a flagsChanged event of `key` itself is its press.
    ///
    /// Without side bits the shared bit says only that one of the pair is down,
    /// and a flagsChanged of `key` is a transition of `key`: a press when it was
    /// up, a release (with the other side still held) when it was down. A repeat
    /// is neither — a posting process may mark a held key's repeated downs as
    /// autorepeat — so it leaves the key as it was: a repeat of a press this
    /// monitor never saw (it started mid-hold) is the app's, not a new press.
    static func isPressed(_ key: Int64, flags: UInt64, wasDown: Bool, isRepeat: Bool = false) -> Bool {
        guard isSideless(key, flags: flags) else { return isDown(key, flags: flags) }
        guard flags & sharedMask(for: key) != 0 else { return false }
        return isRepeat ? wasDown : !wasDown
    }

    /// Whether `key` may still be down, for reconciling a recorded press against
    /// an unrelated event. Side-less flags with the shared bit set cannot rule it out.
    static func mayBeDown(_ key: Int64, flags: UInt64) -> Bool {
        isDown(key, flags: flags)
            || (isSideless(key, flags: flags) && flags & sharedMask(for: key) != 0)
    }

    static func opposite(_ key: Int64) -> Int64 {
        switch key {
        case 54: return 55
        case 55: return 54
        case 61: return 58
        case 58: return 61
        case 62: return 59
        case 59: return 62
        case 56: return 60
        case 60: return 56
        default: return -1
        }
    }
}
