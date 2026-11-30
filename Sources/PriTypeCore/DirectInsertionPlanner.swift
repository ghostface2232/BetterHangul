import Foundation

// MARK: - KeyEventDedup
//
// Some hosts (observed: KakaoTalk) deliver the SAME physical keyDown to the IME twice,
// which makes each backspace decompose two jamo and each character double up. The
// second delivery is the very same event object re-sent, so it carries the very same
// `NSEvent.timestamp` — the instant the window server stamped the press. Two presses
// of one key, however fast, are two events with two different stamps.
//
// So identity, not proximity, is what marks a re-delivery: same timestamp AND same key
// information. A time WINDOW cannot tell a re-delivery from a fast typist, a key
// repeated by a macro, or two keyboards typing at once — it only moves where the
// false positives start. `NSEvent.timestamp` says when an event happened; it does not
// promise that events close together are the same event.
// https://developer.apple.com/documentation/appkit/nsevent/timestamp
//
// auto-repeat events (a real key HOLD) carry isARepeat=true and are never deduped:
// their stamps differ anyway, but the guard keeps that explicit.
//
// A host that re-delivers with a FRESHLY generated timestamp is not covered here, and
// must not be until there is a sample from that host showing what it does preserve.
// Pure + testable.

struct KeyDownSnapshot: Equatable {
    let timestamp: TimeInterval
    let keyCode: UInt16
    let isARepeat: Bool
    var characters: String?
    var modifiers: UInt = 0
}

enum KeyEventDedup {
    static func isDuplicate(_ event: KeyDownSnapshot, previous: KeyDownSnapshot?) -> Bool {
        guard let previous,
              !event.isARepeat, !previous.isARepeat,
              event.keyCode == previous.keyCode,
              event.characters == previous.characters,
              event.modifiers == previous.modifiers else { return false }
        return event.timestamp == previous.timestamp
    }
}

// MARK: - Direct-insertion range checks

enum DirectInsertionPlanner {
    /// Same sanity ceiling used elsewhere to reject Chromium's garbage range values.
    static let maxReasonableLocation = 10_000_000

    static func isUsableCollapsedSelection(_ selection: NSRange) -> Bool {
        selection.location != NSNotFound
            && selection.location >= 0
            && selection.location < maxReasonableLocation
            && selection.length == 0
    }

    /// Identity guard for a tracked real-text preedit. The exact original range and
    /// its contents must still exist, and the caret must remain immediately after it.
    /// Looking only behind the current caret is insufficient: after a move to another
    /// identical string (ABA), it would authorize overwriting unrelated text.
    /// - Parameters:
    ///   - selectionRange: the client's current selection.
    ///   - liveRange: exact document range originally written by the adapter.
    ///   - actualSubstring: the document text currently at `liveRange` (nil if
    ///     unreadable). Read only once the caret is found right after that range:
    ///     with the caret elsewhere the offsets may name another field's text.
    ///   - expectedText: the string we last wrote as the live preedit.
    static func liveRegionIsVerified(
        selectionRange: NSRange,
        liveRange: NSRange,
        actualSubstring: @autoclosure () -> String?,
        expectedText: String
    ) -> Bool {
        guard liveRange.location != NSNotFound,
              liveRange.location >= 0,
              liveRange.location < maxReasonableLocation,
              liveRange.length == expectedText.utf16.count,
              isUsableCollapsedSelection(selectionRange),
              selectionRange.location == NSMaxRange(liveRange) else { return false }
        return actualSubstring() == expectedText
    }
}
