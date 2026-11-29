import Testing
import Cocoa
import InputMethodKit
@testable import PriTypeCore
import PriTypeIMKHarness

// MARK: - Caret-stability guard (prevents click/arrow corruption)

@Suite("DirectInsertion caret-stability guard")
struct DirectInsertionStabilityTests {

    @Test("No tracking ⇒ always safe")
    func nothingTracked() {
        #expect(DirectInsertionPlanner.isUsableCollapsedSelection(NSRange(location: 5, length: 0)))
    }

    @Test("Read-back matches the tracked preedit ⇒ verified")
    func matchVerified() {
        // doc "...가", caret right after the live "가" (len 1), read-back == "가"
        #expect(DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: NSRange(location: 3, length: 0),
            liveRange: NSRange(location: 2, length: 1),
            actualSubstring: "가", expectedText: "가"))
    }

    @Test("Caret moved to an identical string (ABA) ⇒ NOT verified")
    func forwardMoveRejected() {
        // The text behind the new caret is also "가", but it is not the exact range
        // originally written by the adapter.
        #expect(!DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: NSRange(location: 5, length: 0),
            liveRange: NSRange(location: 2, length: 1),
            actualSubstring: "가", expectedText: "가"))
    }

    @Test("Caret moved BEFORE the live region (cursor < len) ⇒ NOT verified")
    func backwardMoveRejected() {
        #expect(!DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: NSRange(location: 0, length: 0),
            liveRange: NSRange(location: 2, length: 1),
            actualSubstring: "가", expectedText: "가"))
    }

    @Test("Unreadable region (nil) ⇒ NOT verified")
    func unreadableRejected() {
        #expect(!DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: NSRange(location: 3, length: 0),
            liveRange: NSRange(location: 2, length: 1),
            actualSubstring: nil, expectedText: "가"))
    }

    @Test("NSNotFound / garbage caret ⇒ NOT verified")
    func garbageCaretRejected() {
        #expect(!DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: NSRange(location: NSNotFound, length: 0),
            liveRange: NSRange(location: 2, length: 1),
            actualSubstring: "가", expectedText: "가"))
        #expect(!DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: NSRange(location: 20_000_000, length: 0),
            liveRange: NSRange(location: 2, length: 1),
            actualSubstring: "가", expectedText: "가"))
    }
}

// MARK: - Adapter/session integration with a fake IMKTextInput

final class FakeIMKTextInput: NSObject, IMKTextInput {
    private(set) var document: String
    private(set) var markedText = ""
    private(set) var insertCalls: [(String, NSRange)] = []
    var selection: NSRange

    init(document: String = "") {
        self.document = document
        self.selection = NSRange(location: document.utf16.count, length: 0)
    }

    func replaceDocument(_ text: String, selection: NSRange) {
        document = text
        self.selection = selection
    }

    func insertText(_ string: Any!, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        insertCalls.append((text, replacementRange))

        if replacementRange.location == NSNotFound {
            // Canonical marked-text commit. The fake keeps marked text outside the
            // real document until this operation, then inserts it at the caret. When
            // the host selection is invalid, append deterministically for assertions.
            let location = selection.location == NSNotFound ? document.utf16.count : selection.location
            replaceUTF16(range: NSRange(location: location, length: 0), with: text)
            markedText = ""
        } else {
            replaceUTF16(range: replacementRange, with: text)
        }
    }

    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    }

    func selectedRange() -> NSRange { selection }
    func markedRange() -> NSRange {
        markedText.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: markedText.utf16.count)
    }
    func attributedSubstring(from range: NSRange) -> NSAttributedString? {
        guard range.location != NSNotFound,
              range.location >= 0,
              range.length >= 0,
              NSMaxRange(range) <= document.utf16.count else { return nil }
        let units = Array(document.utf16)[range.location..<NSMaxRange(range)]
        return NSAttributedString(string: String(decoding: units, as: UTF16.self))
    }
    func length() -> Int { document.utf16.count }
    func characterIndex(
        for point: NSPoint,
        tracking mappingMode: IMKLocationToOffsetMappingMode,
        inMarkedRange: UnsafeMutablePointer<ObjCBool>?
    ) -> Int { NSNotFound }
    func attributes(
        forCharacterIndex index: Int,
        lineHeightRectangle lineRect: UnsafeMutablePointer<NSRect>?
    ) -> [AnyHashable: Any]? { nil }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { "com.nousresearch.hermes" }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { true }
    func uniqueClientIdentifierString() -> String! { "fake-imk-client" }
    func string(from range: NSRange, actualRange: NSRangePointer?) -> String! {
        actualRange?.pointee = range
        return attributedSubstring(from: range)?.string
    }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        actualRange?.pointee = range
        return .zero
    }

    private func replaceUTF16(range: NSRange, with text: String) {
        var units = Array(document.utf16)
        guard range.location >= 0, NSMaxRange(range) <= units.count else { return }
        units.replaceSubrange(range.location..<NSMaxRange(range), with: text.utf16)
        document = String(decoding: units, as: UTF16.self)
        selection = NSRange(location: range.location + text.utf16.count, length: 0)
    }
}

@Suite("Direct insertion session state")
struct DirectInsertionSessionTests {
    private func makeSession() -> (HangulComposer, FakeIMKTextInput, InputSession) {
        let composer = HangulComposer(configuration: MockConfiguration())
        let client = FakeIMKTextInput()
        let context = ClientContext(
            bundleId: "com.nousresearch.hermes",
            hasTextInputCapability: true,
            isLikelyDesktopArea: false,
            documentAccessSafe: true
        )
        return (composer, client, InputSession(client: client, context: context, composer: composer))
    }

    @Test("Backspace decomposition stops at the committed boundary")
    func backspaceStopsAtCommittedBoundary() {
        // Exercised against the REAL DirectInsertionAdapter (not a mock mirror),
        // so the adapter's live-range tracking and state machine are covered. A
        // native host's: Hermes marks what Backspace leaves (see
        // `IMKIntegrationTests.hermesBackspaceTakesOneJamo`), and this fake keeps
        // no marked text in its document.
        let composer = HangulComposer(configuration: MockConfiguration())
        let client = FakeIMKTextInput()
        DirectInsertionAdapter.noteReadsBack("com.apple.TextEdit")
        let adapter = DirectInsertionAdapter(client: client, bundleId: "com.apple.TextEdit")

        // Commit 가 with a space, then start a fresh syllable on top of it.
        for (char, code): (String, UInt16) in [("r", 15), ("k", 40)] {
            _ = composer.handle(TestEventFactory.keyEvent(char: char, keyCode: code)!, delegate: adapter)
        }
        _ = composer.handle(TestEventFactory.keyEvent(char: " ", keyCode: KeyCode.space)!, delegate: adapter)
        let committed = client.document
        #expect(committed == "가 ", "setup produced '\(committed)'")

        let callsAfterCommit = client.insertCalls.count
        for (char, code): (String, UInt16) in [("s", 1), ("k", 40)] {  // ㄴ, 나
            _ = composer.handle(TestEventFactory.keyEvent(char: char, keyCode: code)!, delegate: adapter)
        }
        #expect(client.document == committed + "나")

        // Decompose the live syllable away. The committed prefix must survive, and
        // the adapter must only ever rewrite its own tracked live range — any write
        // reaching further back would show up as a replacement spanning it.
        #expect(composer.handle(TestEventFactory.keyEvent(char: "\u{7F}", keyCode: KeyCode.backspace)!, delegate: adapter))
        #expect(client.document == committed + "ㄴ", "got '\(client.document)'")
        // The last jamo is committed as real text and the key goes to the host,
        // whose own deleteBackward removes it.
        #expect(!composer.handle(TestEventFactory.keyEvent(char: "\u{7F}", keyCode: KeyCode.backspace)!, delegate: adapter))
        #expect(client.document == committed + "ㄴ", "got '\(client.document)'")
        let afterHostDelete = String(client.document.dropLast())
        client.replaceDocument(afterHostDelete, selection: NSRange(location: afterHostDelete.utf16.count, length: 0))
        #expect(client.document == committed, "preedit removal must not eat committed text; got '\(client.document)'")
        #expect(!composer.hasActiveComposition)

        // Every write the adapter made after the commit must start at or after the
        // committed boundary. A destructive implementation that deleted committed
        // text would land a replacement range reaching in front of it — the
        // assertion the previous mock-based version could not actually make.
        // The syllable's first write goes where the host's caret is and replaces
        // nothing; every rewrite after it targets the range that write made.
        let writesDuringComposition = client.insertCalls.dropFirst(callsAfterCommit)
        #expect(!writesDuringComposition.isEmpty, "adapter performed no writes")
        #expect(writesDuringComposition.first?.1.location == NSNotFound,
                "the first write is an insertion at the host's caret")
        for (text, range) in writesDuringComposition.dropFirst() {
            #expect(range.location != NSNotFound,
                    "a rewrite must target an explicit range, wrote '\(text)'")
            #expect(range.location >= committed.utf16.count,
                    "write '\(text)' at \(range) reached into committed text")
        }

        // With no preedit left the key passes through to the host rather than
        // PriType deleting committed text itself.
        #expect(!composer.handle(TestEventFactory.keyEvent(char: "\u{7F}", keyCode: KeyCode.backspace)!, delegate: adapter))
        #expect(client.document == committed, "got '\(client.document)'")
    }

    @Test func rearmedSessionIgnoresQueuedFocusLoss() throws {
        let (composer, client, session) = makeSession()
        var handler: (@Sendable (String?) -> Void)?
        func arm() {
            session.armFocusLossFinalizer {
                handler = $0
                return NSObject()
            }
        }
        arm()
        let queued = try #require(handler)
        session.disarmFocusLossFinalizer()
        arm()
        defer { session.disarmFocusLossFinalizer() }
        _ = composer.handle(TestEventFactory.keyEvent(char: "r", keyCode: 15)!, delegate: session.adapter)
        queued(client.bundleIdentifier())
        #expect(composer.hasActiveComposition)
        handler?(client.bundleIdentifier())
        #expect(!composer.hasActiveComposition)
    }

    @Test func escapeEndsMarkedFallback() {
        let (composer, client, session) = makeSession()
        client.selection = NSRange(location: NSNotFound, length: 0)
        _ = composer.handle(TestEventFactory.keyEvent(char: "r", keyCode: 15)!, delegate: session.adapter)
        #expect(client.markedText == "ㄱ")
        _ = composer.handle(TestEventFactory.keyEvent(char: "\u{1B}", keyCode: 53)!, delegate: session.adapter)
        #expect(client.markedText.isEmpty)
        #expect(client.document == "ㄱ", "Escape keeps the jamo as typed")
        client.selection = NSRange(location: 1, length: 0)
        _ = session.prepareForInput()
        _ = composer.handle(TestEventFactory.keyEvent(char: "s", keyCode: 1)!, delegate: session.adapter)
        #expect(client.markedText.isEmpty, "the next syllable is direct again")
        #expect(client.document == "ㄱㄴ")
    }

    @Test("Invalid selection commits old real text and finalizes fallback on mode/focus changes")
    func invalidSelectionFallbackFinalize() {
        for reason in [CompositionFinalizeReason.modeTransition, .appDeactivate] {
            let (composer, client, session) = makeSession()
            _ = composer.handle(TestEventFactory.keyEvent(char: "r", keyCode: 15)!, delegate: session.adapter)
            #expect(client.document == "ㄱ")
            #expect(session.adapter is DirectInsertionAdapter)

            client.selection = NSRange(location: NSNotFound, length: 0)
            session.prepareForInput()
            _ = composer.handle(TestEventFactory.keyEvent(char: "k", keyCode: 40)!, delegate: session.adapter)

            #expect(client.document == "ㄱ", "The previous real preedit must remain committed exactly once")
            #expect(client.markedText == "ㅏ", "The current key must start a fresh marked fallback")
            #expect(session.finalize(reason: reason))
            #expect(client.document == "ㄱㅏ", "Finalization must commit marked fallback instead of dropping it")
            #expect(client.markedText.isEmpty)
        }
    }

    @Test("Caret move to identical text never rewrites the ABA location")
    func identicalTextCaretMove() {
        let (composer, client, session) = makeSession()
        _ = composer.handle(TestEventFactory.keyEvent(char: "r", keyCode: 15)!, delegate: session.adapter)
        #expect(client.document == "ㄱ")

        client.replaceDocument("ㄱxㄱ", selection: NSRange(location: 3, length: 0))
        session.prepareForInput()
        #expect(composer.localTextBuffer.isEmpty, "the caret has left what was typed")
        _ = composer.handle(TestEventFactory.keyEvent(char: "k", keyCode: 40)!, delegate: session.adapter)

        #expect(client.document == "ㄱxㄱㅏ")
        #expect(!client.document.contains("가"), "The identical text at the new caret is not the live range")
    }

    @Test("Direct-live focus finalization does not duplicate real text")
    func directLiveFinalize() {
        let (composer, client, session) = makeSession()
        _ = composer.handle(TestEventFactory.keyEvent(char: "r", keyCode: 15)!, delegate: session.adapter)

        #expect(session.finalize(reason: .appDeactivate))
        #expect(client.document == "ㄱ")
        #expect(client.insertCalls.count == 1)
    }
}

// MARK: - Hosts that cannot read their text back

/// A terminal as Ghostty's `NSTextInputClient` is: it keeps no document the input
/// method can see. With no selection it answers (0,0) for the selection and the
/// marked range and nil for every substring, and it sends whatever `insertText`
/// hands it to the shell, ignoring the replacement range.
final class TerminalLikeIMKTextInput: NSObject, IMKTextInput {
    private(set) var output = ""
    private(set) var markedText = ""

    func insertText(_ string: Any!, replacementRange: NSRange) {
        output += (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        markedText = ""
    }

    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    }

    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func markedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func attributedSubstring(from range: NSRange) -> NSAttributedString? { nil }
    func length() -> Int { 0 }
    func characterIndex(
        for point: NSPoint,
        tracking mappingMode: IMKLocationToOffsetMappingMode,
        inMarkedRange: UnsafeMutablePointer<ObjCBool>?
    ) -> Int { 0 }
    func attributes(
        forCharacterIndex index: Int,
        lineHeightRectangle lineRect: UnsafeMutablePointer<NSRect>?
    ) -> [AnyHashable: Any]? { nil }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { "com.mitchellh.ghostty" }
    func windowLevel() -> CGWindowLevel { 0 }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { true }
    func uniqueClientIdentifierString() -> String! { "terminal-like-client" }
    func string(from range: NSRange, actualRange: NSRangePointer?) -> String! { nil }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect { .zero }
}

@Suite("Direct insertion in hosts that cannot read their text back")
struct DirectInsertionReadBackTests {
    private static let hangugeo: [(String, UInt16)] = [
        ("g", 5), ("k", 40), ("s", 1), ("r", 15), ("n", 45), ("r", 15), ("d", 2), ("j", 38)
    ]

    @Test("A terminal gets each syllable once, composed as marked text")
    func terminalGetsMarkedText() {
        let composer = HangulComposer(configuration: MockConfiguration())
        let client = TerminalLikeIMKTextInput()
        let adapter = DirectInsertionAdapter(client: client, bundleId: "com.mitchellh.ghostty")
        for (char, code) in Self.hangugeo {
            _ = composer.handle(TestEventFactory.keyEvent(char: char, keyCode: code)!, delegate: adapter)
        }
        #expect(client.output == "한국", "got '\(client.output)'")
        #expect(client.markedText == "어")
    }

    @Test("An app's first syllable at the start of a field is marked; once read back, the app gets real text")
    func firstSyllableProvesTheApp() {
        let bundleId = "com.pritype.test.reads-back-later"
        let composer = HangulComposer(configuration: MockConfiguration())
        let client = FakeIMKTextInput()
        let adapter = DirectInsertionAdapter(client: client, bundleId: bundleId)
        for (char, code): (String, UInt16) in [("r", 15), ("k", 40), ("r", 15)] {
            _ = composer.handle(TestEventFactory.keyEvent(char: char, keyCode: code)!, delegate: adapter)
        }
        #expect(client.document.isEmpty, "nothing is written before the app reads back")
        #expect(client.markedText == "각")

        // 각 + ㅏ: 가 is committed, and the 가 in front of the caret reads back.
        _ = composer.handle(TestEventFactory.keyEvent(char: "k", keyCode: 40)!, delegate: adapter)
        #expect(client.document == "가가", "got '\(client.document)'")
        #expect(client.markedText.isEmpty)

        // Another field of the same app gets real text from its first key.
        let next = FakeIMKTextInput()
        let nextAdapter = DirectInsertionAdapter(client: next, bundleId: bundleId)
        _ = composer.handle(TestEventFactory.keyEvent(char: " ", keyCode: KeyCode.space)!, delegate: adapter)
        _ = composer.handle(TestEventFactory.keyEvent(char: "r", keyCode: 15)!, delegate: nextAdapter)
        #expect(next.document == "ㄱ")
        #expect(next.markedText.isEmpty)
    }

    @Test("Hermes gets real text from its first key, with nothing read back")
    func hermesNeedsNoReadBack() {
        // The Hermes ID no other test seeds: this must hold without the memory.
        let composer = HangulComposer(configuration: MockConfiguration())
        let client = FakeIMKTextInput()
        let adapter = DirectInsertionAdapter(client: client, bundleId: "com.nousresearch.hermes.setup")
        _ = composer.handle(TestEventFactory.keyEvent(char: "r", keyCode: 15)!, delegate: adapter)
        #expect(client.document == "ㄱ")
        #expect(client.markedText.isEmpty)
    }
}

// MARK: - Electron/Chromium denylist (direct insertion physically impossible)

@Suite("DirectInsertion denylist")
struct DirectInsertionDenylistTests {

    @Test("Electron / browser hosts are denied")
    func electronDenied() {
        for id in [
            "com.anthropic.claudefordesktop",
            "com.microsoft.VSCode",
            "com.tinyspeck.slackmacgap",
            "com.google.Chrome",
            "org.mozilla.firefox",
            "com.apple.Safari"
        ] {
            #expect(ClientCompatibilityPolicy.directInsertionDenied(bundleId: id), "should deny \(id)")
        }
    }

    @Test("Keyword heuristic catches unlisted Electron/Chromium wrappers")
    func keywordHeuristic() {
        #expect(ClientCompatibilityPolicy.directInsertionDenied(bundleId: "com.example.MyElectronApp"))
        #expect(ClientCompatibilityPolicy.directInsertionDenied(bundleId: "org.chromium.Chromium"))
        #expect(ClientCompatibilityPolicy.directInsertionDenied(bundleId: "com.vendor.someChromeThing"))
    }

    @Test("Native AppKit hosts are NOT denied")
    func nativeAllowed() {
        for id in [
            "com.kakao.KakaoTalkMac",
            "com.apple.Notes",
            "com.apple.TextEdit",
            "com.apple.dt.Xcode"
        ] {
            #expect(!ClientCompatibilityPolicy.directInsertionDenied(bundleId: id), "should allow \(id)")
        }
    }
}

// MARK: - Duplicate keyDown suppression

@Suite("KeyEventDedup")
struct KeyEventDedupTests {
    private func snap(_ t: TimeInterval, _ code: UInt16, _ repeat_: Bool = false) -> KeyDownSnapshot {
        KeyDownSnapshot(timestamp: t, keyCode: code, isARepeat: repeat_)
    }

    @Test("Exact re-delivery (same timestamp, same key) is a duplicate")
    func exactDuplicate() {
        #expect(KeyEventDedup.isDuplicate(snap(100.0, 51), previous: snap(100.0, 51)))
    }

    @Test("A different press time is a different press, however close")
    func fastSecondPressSurvives() {
        // 30 ms apart: a fast typist, a macro, or a second keyboard. Two stamps,
        // two presses — nothing here may collapse them into one.
        #expect(!KeyEventDedup.isDuplicate(snap(100.03, 51), previous: snap(100.0, 51)))
        // Even a tenth of a millisecond apart is still two events.
        #expect(!KeyEventDedup.isDuplicate(snap(100.0001, 51), previous: snap(100.0, 51)))
    }

    @Test("Far apart is not a duplicate either")
    func farApart() {
        #expect(!KeyEventDedup.isDuplicate(snap(100.2, 51), previous: snap(100.0, 51)))
    }

    @Test("Different keyCode is never a duplicate (fast typing)")
    func differentKey() {
        #expect(!KeyEventDedup.isDuplicate(snap(100.0, 40), previous: snap(100.0, 51)))
    }

    @Test("Auto-repeat events are never treated as duplicates")
    func autoRepeatExempt() {
        // new is a repeat
        #expect(!KeyEventDedup.isDuplicate(snap(100.0, 51, true), previous: snap(100.0, 51, false)))
        // previous was a repeat (held key)
        #expect(!KeyEventDedup.isDuplicate(snap(100.0, 51, false), previous: snap(100.0, 51, true)))
    }

    @Test("Different characters or modifiers are not the same event")
    func differentInput() {
        let previous = KeyDownSnapshot(timestamp: 100, keyCode: 0, isARepeat: false, characters: "a", modifiers: 0)
        let shifted = KeyDownSnapshot(timestamp: 100, keyCode: 0, isARepeat: false, characters: "A", modifiers: 0x20000)
        #expect(!KeyEventDedup.isDuplicate(shifted, previous: previous))
    }

    @Test("No previous event ⇒ not a duplicate")
    func noPrevious() {
        #expect(!KeyEventDedup.isDuplicate(snap(100.0, 51), previous: nil))
    }

    @Test("A third delivery of the same event is dropped too")
    func tripleDelivery() {
        let event = snap(100.0, 51)
        #expect(KeyEventDedup.isDuplicate(event, previous: event))
    }
}

// MARK: - Commit-before-mark ordering invariant (marked-text mode)

@Suite("Commit-before-mark ordering")
struct CommitBeforeMarkOrderingTests {

    /// On a syllable boundary (받침 migration), the previous syllable must be
    /// committed via insertText BEFORE the new syllable is shown via setMarkedText.
    /// This is the load-bearing invariant for both the Windows-feel marked path and
    /// the experimental direct-insertion path.
    @Test("받침 migration commits previous syllable before marking the new one")
    func migrationOrdering() {
        let composer = HangulComposer(configuration: MockConfiguration())
        let delegate = MockComposerDelegate()

        // Type 안 (ㅇ ㅏ ㄴ)
        _ = composer.handle(TestEventFactory.keyEvent(char: "d", keyCode: 2)!, delegate: delegate)
        _ = composer.handle(TestEventFactory.keyEvent(char: "k", keyCode: 40)!, delegate: delegate)
        _ = composer.handle(TestEventFactory.keyEvent(char: "s", keyCode: 1)!, delegate: delegate)

        // Reset the call log, then trigger migration with ㅏ: 안 + ㅏ -> 아 + 나
        delegate.orderedCalls = []
        _ = composer.handle(TestEventFactory.keyEvent(char: "k", keyCode: 40)!, delegate: delegate)

        #expect(delegate.orderedCalls == ["insert:아", "mark:나"],
                "Expected commit(아) before mark(나), got \(delegate.orderedCalls)")
    }
}

@Suite("Legacy client focus recovery")
struct LegacyClientFocusRecoveryTests {
    @Test("Empty supported attributes survive activation and repeated context refresh")
    func reactivationKeepsKoreanWorking() {
        let client = FakeIMKTextInput()
        let composer = HangulComposer(configuration: MockConfiguration())
        let session = InputSession(client: client,
            context: ClientContextDetector.analyzeForActivation(client: client), composer: composer)
        #expect(session.context.bundleId == client.bundleIdentifier())
        for _ in 0..<3 {
            session.markContextStale()
            // Read only under a Secure Input warning: the one time it is used.
            session.refreshContext(ClientContextDetector.analyze(client: client, secureInputActive: true))
            #expect(!session.context.hasTextInputCapability)
            #expect(!SecureInputPolicy.shouldPassThrough(SecureInputSignals(
                bundleId: session.context.bundleId,
                hasTextInputCapability: session.context.hasTextInputCapability,
                hasInvalidSelection: false, hasGlobalSecureInput: false)))
            composer.setInputMode(.english)
            composer.setInputMode(.korean)
            #expect(composer.handle(TestEventFactory.keyEvent(char: "r", keyCode: 15)!, delegate: session.adapter))
            #expect(composer.handle(TestEventFactory.keyEvent(char: "k", keyCode: 40)!, delegate: session.adapter))
            #expect(composer.hasActiveComposition)
            session.finalize(reason: .deactivateServer)
        }
        #expect(client.document == "가가가")
    }
}

// MARK: - Direct insertion and the decomposed-syllable rewrite

@Suite("Direct insertion meets the syllable rewrite")
struct DirectInsertionPrecomposeTests {

    @Test("Real-text composition counts as this IME's own output")
    func liveTextIsOwnOutput() {
        let client = FakeTextClient()
        DirectInsertionAdapter.noteReadsBack("com.pritype.test")
        let adapter = DirectInsertionAdapter(client: client, bundleId: "com.pritype.test")
        adapter.setMarkedText("가")          // written as real text, not marked
        adapter.insertText("가")             // and committed in place
        #expect(client.text == "가")
        client.resetQueryCounts()

        adapter.precomposeSyllableBeforeCursor(followsBackspace: false)
        #expect(client.selectionQueries == 0, "Everything it writes is precomposed")
        #expect(client.calls.filter { $0.description.hasPrefix("insert") }.count == 2)
    }

    @Test("A rewrite is forgotten once real-text composition writes over the caret")
    func liveTextForgetsTheRewrite() {
        let client = FakeTextClient()
        DirectInsertionAdapter.noteReadsBack("com.pritype.test")
        let adapter = DirectInsertionAdapter(client: client, bundleId: "com.pritype.test")
        client.insertText("\u{1100}\u{1161}\u{11A8}", replacementRange: NSRange(location: NSNotFound, length: 0))
        adapter.precomposeSyllableBeforeCursor(followsBackspace: false)
        #expect(client.text == "각", "The pasted syllable is rewritten whole")

        // Typing moves on; the remembered rewrite must not outlive it.
        adapter.setMarkedText("나")
        client.clearLog()
        adapter.precomposeSyllableBeforeCursor(followsBackspace: true)
        #expect(client.calls.isEmpty, "Nothing to rewrite after our own output")
    }
}
