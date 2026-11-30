import Cocoa
import InputMethodKit
import os

// MARK: - InputDeliveryMode

/// How composition output reaches the focused client.
enum InputDeliveryMode: Equatable {
    case immediate          // Finder desktop: defer, no marked window
    case directInsertion    // EXPERIMENTAL: real-text in-place rewrite
    case markedText         // Default: canonical marked-text composition
}

// MARK: - TextDeliveryPolicy

/// Single decision point for how composition is delivered to a client.
///
/// Default is canonical marked text. Direct insertion (experimental) is attempted in
/// every app when the flag is ON (and always for Hermes) — there is no per-app
/// allowlist. Two gates remain: the activation probe `documentAccessSafe` (apps that
/// cannot report a usable selection range, e.g. terminals, physically cannot do
/// in-place rewrites) and the Electron/browser denylist in `ClientCompatibilityPolicy`
/// (their selection reports lag the document). Both keep the marked-text path. Apps that pass the probe but misbehave at runtime degrade to
/// marked text via the adapter's caret-stability guard / bail path — so enabling it
/// everywhere never corrupts text, it just falls back where it can't work.
enum TextDeliveryPolicy {
    static func mode(for context: ClientContext) -> InputDeliveryMode {
        if context.shouldUseImmediateMode {
            return .immediate
        }
        let wantsDirectInsertion = ConfigurationManager.shared.experimentalDirectInsertion
            || ClientCompatibilityPolicy.prefersDirectInsertionForComposition(bundleId: context.bundleId)
        if wantsDirectInsertion,
           context.documentAccessSafe,
           !ClientCompatibilityPolicy.directInsertionDenied(bundleId: context.bundleId) {
            return .directInsertion
        }
        return .markedText
    }

    static func makeAdapter(for client: IMKTextInput, context: ClientContext) -> BaseClientAdapter {
        switch mode(for: context) {
        case .immediate:
            return ImmediateModeAdapter(client: client, bundleId: context.bundleId)
        case .directInsertion:
            DebugLogger.log("TextDeliveryPolicy: DirectInsertionAdapter (experimental) for \(context.bundleId)")
            return DirectInsertionAdapter(client: client, bundleId: context.bundleId)
        case .markedText:
            return MarkedTextAdapter(client: client, bundleId: context.bundleId)
        }
    }
}

// MARK: - PreeditUnderline

/// Marked-text attributes chosen to make the composition underline invisible
/// WHERE THE OS STILL HONORS IME ATTRIBUTES (the underline is pure decoration;
/// the marked range and commit semantics are untouched either way).
///
/// ⚠️ TRANSPORT REALITY on macOS 26 (measured 2026-06 with an NSTextInputClient
/// probe on the live IMK path, enumerating every payload we can send): underline
/// style 0 + `.clear`, single + alpha-1/255, `NSMarkedClauseSegment` 1…9 (every
/// TSM hilite category incl. kNoHilite), and even an attribute-LESS string ALL
/// arrive at the client as the same regenerated pair `NSUnderline=2 + accent
/// blue`. The receiving framework discards IME-provided styling and synthesizes
/// the system marked-text style — distinct categories that carry distinct styles
/// in `IMKInputController.mark(forStyle:at:)` dictionaries (e.g. style 3 → gray
/// U=3, style 4 → gray U=1) arrive indistinguishable, so the channel is fully
/// dead, not merely quantized. On macOS 26 NO setMarkedText attributes can hide
/// the composition underline, for any IME (Apple's Korean IME draws the same
/// underline). The only underline-free composition is to not use marked text at
/// all — `DirectInsertionAdapter` via `experimentalDirectInsertion`.
///
/// On older macOS the attributes pass through, and there no single set hides the
/// underline in every renderer — verified against the engine sources (Chromium
/// `render_widget_host_view_cocoa.mm` + `styleable_marker_painter.cc`, WebKit
/// `WebViewImpl.mm` + `TextBoxPainter.cpp`):
///
///                          AppKit      WebKit(Safari)   Blink(Chromium/Electron)
///   style 0                hidden      VISIBLE¹         VISIBLE (thin black)
///   style 1 + .clear       hidden      hidden²          VISIBLE (text color)³
///   style 1 + alpha 1/255  hidden      VISIBLE¹         hidden (painted at 0.4%)
///
/// ¹ WebKit/Blink check only the attribute's PRESENCE; the 0 value is ignored, and a
///   non-clear color is repainted in the system accent color by modern WebKit.
/// ² WebKit special-cases exactly `NSColor.clear` at extraction, and an alpha-0 color
///   is also skipped at paint (`Color::isVisible()`), so clear is doubly safe there.
/// ³ Blink substitutes the TEXT color for a fully transparent underline
///   (`StyleableMarker::UseTextColor`) — clear makes the underline VISIBLE there;
///   alpha 1/255 fails the exact-transparent compare and paints imperceptibly.
///
/// Omitting the attribute entirely is worse everywhere it matters: AppKit applies
/// its default marked-text style (underline) and WebKit falls back to an opaque
/// yellow composition highlight. Hence: always send the attribute, engine-tuned.
enum PreeditUnderline {
    static func attributes(forBundleId bundleId: String) -> [NSAttributedString.Key: Any] {
        switch ClientCompatibilityPolicy.compositionRenderer(bundleId: bundleId) {
        case .blink:
            return [
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .underlineColor: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1.0 / 255.0)
            ]
        case .system:
            return [
                .underlineStyle: 0,
                .underlineColor: NSColor.clear
            ]
        }
    }
}

// MARK: - BaseClientAdapter

/// Base adapter class with common IMKTextInput operations
/// Subclasses override setMarkedText for different behaviors
class BaseClientAdapter: NSObject, HangulComposerDelegate {
    let client: IMKTextInput

    /// Host bundle id, for engine-tuned preedit styling.
    let bundleId: String

    /// Engine-tuned attributes for the composition preedit (effective only on
    /// macOS versions that honor IME attributes — see `PreeditUnderline`).
    let preeditAttributes: CFDictionary

    /// The delivery mode this adapter implements. Used by `InputSession` to detect
    /// when the resolved policy no longer matches the live adapter (e.g. the
    /// experimental flag flipped mid-session) and the adapter must be rebuilt.
    var deliveryMode: InputDeliveryMode { .markedText }

    // MARK: What the session tells every adapter
    //
    // Only an adapter that writes the syllable as real text has anything to do
    // with these: marked text is the host's to track. They are here so that
    // nothing outside this file asks which adapter it is talking to.

    /// Set while IMK is deactivating the field inside a call a keystroke made into
    /// the host (`InputSession.hostMayDropEdits`).
    var hostMayDropEdits = false

    /// Set while IMK may still retire the controller this adapter's session
    /// belongs to (`InputSession.mayStillBeRetired`).
    var mayStillBeRetired = false

    /// Whether the syllable being typed is shown as marked text, which only a
    /// commit puts into the document.
    var showsSyllableAsMarkedText: Bool { true }

    /// Check, before a key composes, that the syllable being typed is still
    /// where it was written.
    /// - Returns: `true` when it is not: it has ended, and the key starts anew.
    func prepareForInput() -> Bool { false }

    /// From here to its end the syllable being typed is shown and committed as
    /// marked text.
    func continueAsMarkedText() {}

    /// The composition ended with nothing to commit, or was dropped: forget
    /// where its syllable stood.
    func resetPreeditTracking() {}

    /// Commit `committed`, the syllable a composition ended with from outside
    /// a key (a click, a focus change, a toggle, ⌘), last shown as `preedit`.
    ///
    /// One insert with no range: the host turns its own marked text into the
    /// committed text. Not through `insertText(_:)`, which records the caret
    /// as following our output: whatever ended the composition may have moved
    /// it.
    func commitEndedComposition(_ committed: String, shownAs preedit: String) {
        client.insertText(committed, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
    }

    /// Commit `syllable` as it is shown, for the Hanja candidates closed
    /// without a choice (`nil`: they kept no syllable). A commit like a key's:
    /// the caret has not moved, and what was learned of the host stands.
    func commitShownSyllable(_ syllable: String?) {
        if let syllable { insertText(syllable) }
    }

    /// The last decomposed-syllable rewrite: where it happened and what it wrote.
    /// The NEXT Backspace finding that same syllable still ending at that same
    /// caret means the host applied neither the rewrite nor the delete that
    /// followed it: either its selection report lags (Chromium/Electron) or it
    /// ignored the replacement range and undid our insert itself. Rewriting again
    /// would re-insert text the host just deleted, so that Backspace is left to
    /// the host, which deletes a jamo as before.
    ///
    /// Only an immediately consecutive Backspace may be suppressed this way, and
    /// anything that moves the caret without a keystroke clears this, so a caret
    /// that merely comes back to the same offset still gets its rewrite.
    private var lastPrecomposed: (caret: Int, syllable: String)?

    /// How many rewrites in a row this host has been seen not to apply. A host
    /// that ignores replacement ranges edits at the caret instead and then deletes
    /// what it just inserted, so every rewrite is wasted AND swallows its
    /// Backspace. Two in a row stop the rewrite for this field: Backspace goes
    /// straight to the host, exactly as it did before this feature existed. A
    /// rewrite the host did apply clears the count, so a host that lagged once in
    /// a long editing session keeps its rewrites.
    private var unappliedRewrites = 0

    /// The refusal this host keeps repeating, and how many times in a row. Google
    /// Docs answers every query with "one character selected at offset 0" and an
    /// empty document, whatever the real caret is: it draws its own text and shows
    /// the input method an empty shell. Asking it again can never help, so the
    /// identical refusal, repeated, ends the questions for this field. Selections
    /// being deleted move with the text, so ordinary editing never looks like it.
    private var repeatedUnusableSelection: (range: NSRange, count: Int)?

    /// Whether the rewrite has given up on this field.
    private var precomposeIsHopeless: Bool {
        unappliedRewrites >= Self.unappliedRewriteLimit
            || (repeatedUnusableSelection?.count ?? 0) >= Self.unusableSelectionLimit
    }

    /// Two in a row are a pattern; one is a single slow moment in a healthy host.
    private static let unappliedRewriteLimit = 2

    /// The same unusable caret three times running is the host's fixed answer.
    private static let unusableSelectionLimit = 3

    /// Whether the caret sits right after text this input method wrote. Everything
    /// it writes is precomposed (`DubeolsikEngine` emits nothing else), so the
    /// character before the caret cannot be a decomposed syllable and the host need
    /// not be asked at all — which covers the most common Backspace of all, the one
    /// that undoes what was just typed. One Backspace consumes it: what stands
    /// before the deleted character is unknown again.
    ///
    /// Every write goes through `noteOwnOutput()`, and everything that moves the
    /// caret through `forgetLastPrecomposedSyllable()` — a key the composer sees, a
    /// click, a focus change. A caret moved with none of those (dropped text, a
    /// paste from the menu bar, a host moving its own caret) leaves this set, and
    /// costs that one Backspace its rewrite; the next one behaves again.
    private var caretFollowsOwnOutput = false

    init(client: IMKTextInput, bundleId: String) {
        self.client = client
        self.bundleId = bundleId
        self.preeditAttributes = PreeditUnderline.attributes(forBundleId: bundleId) as CFDictionary
    }

    func insertText(_ text: String) {
        guard !text.isEmpty else { return }
        // Canonical IMK commit: pass NSNotFound so the host replaces the current
        // marked text automatically. This matches Apple's own input methods and is
        // what native hosts (e.g. KakaoTalk) expect. Passing an explicit marked
        // range here desynced KakaoTalk's composition (stranded marked text +
        // missing commit on focus loss).
        noteOwnOutput()
        client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
    }

    func setMarkedText(_ text: String) {
        // Default: no-op, subclasses override
    }

    func setMarkedTextAfterBackspace(_ text: String) {
        setMarkedText(text)
    }

    func removeLastJamoByBackspace(_ jamo: String) -> Bool {
        insertText(jamo)
        return false
    }

    func textBeforeCursor(length: Int) -> String? {
        let selRange = client.selectedRange()
        guard selRange.location != NSNotFound, selRange.location < 10000000 else { return nil } // Protect against Chromium garbage values

        let location = max(0, selRange.location - length)
        let actualLength = selRange.location - location
        guard actualLength > 0 else { return "" }

        let charRange = NSRange(location: location, length: actualLength)
        return client.attributedSubstring(from: charRange)?.string
    }

    /// Rewrite committed text the host still holds, after confirming it is there.
    ///
    /// Committed text carries no marked range, so IMK tells the input method nothing
    /// when the caret leaves it. The only thing that can stand in for that is the
    /// host's own answer, taken immediately before the edit: a collapsed caret, and
    /// the expected `context` still sitting in front of it. A host that answers with
    /// no caret, or with text that is not the text this edit was computed from, gets
    /// no edit at all — the caller inserts what the user actually typed instead.
    @discardableResult
    func replaceTextBeforeCursor(length: Int, with text: String, verifying context: String) -> TextReplacementResult {
        let contextLength = context.utf16.count
        guard length > 0, contextLength >= length,
              !ClientCompatibilityPolicy.dropsRangedEdits(bundleId: bundleId) else { return .unavailable }

        let selRange = client.selectedRange()
        guard DirectInsertionPlanner.isUsableCollapsedSelection(selRange),
              selRange.location >= contextLength else { return .unavailable }

        // The context is measured from what this input method remembers typing,
        // which is composed (NFC). A host may hold the same text decomposed, where
        // one Hangul syllable is three UTF-16 units instead of one, so a window the
        // size of the composed context would read the middle of a syllable and
        // decide, correctly for what it read, that the text is not the text. Read
        // wide enough for the decomposed form and compare by content.
        let windowLength = min(selRange.location, contextLength * Self.maxUTF16UnitsPerCharacter)
        let windowRange = NSRange(location: selRange.location - windowLength, length: windowLength)

        // Unreadable is not the same as unchanged. A host that cannot show what it
        // holds cannot authorize an edit to it either.
        guard let window = client.attributedSubstring(from: windowRange)?.string,
              window.precomposedStringWithCanonicalMapping
                  .hasSuffix(context.precomposedStringWithCanonicalMapping) else {
            return .unavailable
        }

        // The units actually being replaced have to be the intended ones in the
        // host's own representation, whatever its normalization did in front of
        // them. (For the double-space period they are one space, which is one unit
        // either way — but a caller that replaces something else must not inherit
        // an assumption that only holds for spaces.)
        let replacementRange = NSRange(location: selRange.location - length, length: length)
        guard Array(window.utf16).suffix(length)
                .elementsEqual(Array(context.utf16).suffix(length)) else {
            return .unavailable
        }

        noteOwnOutput()
        client.insertText(text, replacementRange: replacementRange)
        return .issued
    }

    /// A decomposed Hangul syllable is three UTF-16 units where the composed form
    /// is one, and no canonical decomposition in Unicode is longer than four.
    private static let maxUTF16UnitsPerCharacter = 4

    /// Record that the caret now follows text this input method just wrote.
    /// EVERY write to the client from an adapter goes through here.
    func noteOwnOutput() {
        lastPrecomposed = nil
        caretFollowsOwnOutput = true
    }

    func forgetLastPrecomposedSyllable() {
        lastPrecomposed = nil
        caretFollowsOwnOutput = false
    }

    /// Give this host's rewrites another chance, and forget where the caret was.
    /// Called whenever the field may have changed: a click, a focus change, a
    /// composition finalized from outside the keystroke path.
    func resumePrecomposing() {
        unappliedRewrites = 0
        repeatedUnusableSelection = nil
        forgetLastPrecomposedSyllable()
    }

    /// Count a refusal, and say so once when the host is written off.
    private func noteRefusedCaret(_ selRange: NSRange) {
        if let repeated = repeatedUnusableSelection, repeated.range == selRange {
            repeatedUnusableSelection = (selRange, repeated.count + 1)
        } else {
            repeatedUnusableSelection = (selRange, 1)
        }
        if precomposeIsHopeless {
            DebugLogger.log("Precompose: \(bundleId) reports no usable caret; asking it no more")
        }
    }

    func precomposeSyllableBeforeCursor(followsBackspace: Bool) {
        guard !ClientCompatibilityPolicy.dropsRangedEdits(bundleId: bundleId), !precomposeIsHopeless else { return }
        let previous = lastPrecomposed
        lastPrecomposed = nil

        // Deleting this input method's own output needs no questions asked.
        if caretFollowsOwnOutput {
            caretFollowsOwnOutput = false
            return
        }

        let selRange = client.selectedRange()

        // A host that cannot answer says so the same way every time. A caret that
        // is merely too close to the start of the document, or a selection being
        // deleted, is a real answer — counting those would switch the rewrite off
        // in a healthy host, for instance while holding Backspace to clear a field.
        let isRefusal = selRange.location == NSNotFound
            || selRange.location >= DirectInsertionPlanner.maxReasonableLocation
            || selRange.length > 0
        if isRefusal {
            noteRefusedCaret(selRange)
            return
        }
        repeatedUnusableSelection = nil

        // A selection is deleted whole; only a caret deletes by character.
        guard selRange.location >= 2 else { return }

        // Four units: a syllable of three jamo and the one before it.
        let start = max(0, selRange.location - 4)
        let range = NSRange(location: start, length: selRange.location - start)
        guard let before = client.attributedSubstring(from: range)?.string,
              before.utf16.count == range.length,
              let (length, syllable) = CompositionHelpers.decomposedSyllableSuffix(of: before) else { return }

        // The same syllable still ending at the same caret, one Backspace later:
        // the host took neither the rewrite nor the delete, so leave this one to it.
        // The memory stays armed: a host whose report lags by several events would
        // otherwise look untouched again on the NEXT Backspace and be rewritten —
        // re-inserting, at a stale range, text the host has already deleted.
        if followsBackspace, previous?.caret == selRange.location, previous?.syllable == syllable {
            lastPrecomposed = previous
            unappliedRewrites += 1
            if precomposeIsHopeless {
                DebugLogger.log("Precompose: \(bundleId) kept none of its rewrites; leaving Backspace alone")
            }
            return
        }

        // A rewrite the host applied takes the whole syllable with it, so the caret
        // comes back at least two units earlier. A host that dropped the rewrite and
        // deleted one jamo instead leaves it exactly one unit earlier, which is no
        // evidence of anything and must not clear the count.
        if let previous, selRange.location <= previous.caret - 2 {
            unappliedRewrites = 0
        }
        client.insertText(syllable, replacementRange: NSRange(location: selRange.location - length, length: length))
        lastPrecomposed = (caret: selRange.location, syllable: syllable)
    }
}

// MARK: - MarkedTextAdapter

/// Standard adapter with invisible-underline marked text for composition display
final class MarkedTextAdapter: BaseClientAdapter {
    // The renderer is fixed for the session. Only retain individual preedit glyphs.
    private var glyphs: [Unicode.Scalar: NSAttributedString] = [:]

    private func attributedPreedit(_ text: String) -> NSAttributedString {
        guard let scalar = text.unicodeScalars.first, text.utf8.count == scalar.utf8.count else {
            return CFAttributedStringCreate(nil, text as CFString, preeditAttributes) as NSAttributedString
        }
        if let glyph = glyphs[scalar] { return glyph }
        let glyph = CFAttributedStringCreate(nil, text as CFString, preeditAttributes) as NSAttributedString
        if glyphs.count == 128 { glyphs.removeAll(keepingCapacity: true) }
        glyphs[scalar] = glyph
        return glyph
    }

    override func setMarkedText(_ text: String) {
        // Canonical marked-text protocol, matching Apple's own input methods:
        // set the marked text directly with replacementRange = NSNotFound (an
        // empty string clears the composition). No visible underline on composing
        // Hangul (engine-tuned attributes — see `PreeditUnderline`). The previous
        // non-canonical path (clearing via insertText("") over an explicit marked
        // range) left native hosts like KakaoTalk in an inconsistent composition
        // state — a stranded/underlined preedit that never committed on focus loss.
        let attributed = attributedPreedit(text)
        client.setMarkedText(
            attributed,
            selectionRange: NSRange(location: text.utf16.count, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: NSNotFound)
        )
    }
}

// MARK: - ImmediateModeAdapter

/// Immediate mode adapter for non-text contexts (e.g., Finder desktop)
/// Skips setMarkedText to prevent floating composition window
final class ImmediateModeAdapter: BaseClientAdapter {
    override var deliveryMode: InputDeliveryMode { .immediate }
    // Inherits no-op setMarkedText from base class

    /// The jamo was never shown, so there is nothing for the host to delete:
    /// committing it would hand Finder's type-ahead a ㄱ nobody saw.
    override func removeLastJamoByBackspace(_ jamo: String) -> Bool {
        true
    }
}

// MARK: - DirectInsertionAdapter

/// EXPERIMENTAL (Phase 3): Windows-style direct insertion. There is no marked
/// text — the in-progress syllable is written as REAL text and rewritten in place
/// each keystroke. This isolates all direct-insertion state here so `HangulComposer`
/// stays unchanged: the composer keeps calling `insertText`/`setMarkedText` and this
/// adapter reinterprets them as in-place real-text rewrites.
///
/// Selected only when `experimentalDirectInsertion` is ON (or the host is Hermes),
/// the host is not on the `directInsertionDenied` denylist, AND the activation probe
/// found `documentAccessSafe`. OFF by default. See Docs/KoreanWindowsInputFeasibility.md.
final class DirectInsertionAdapter: BaseClientAdapter {
    override var deliveryMode: InputDeliveryMode { .directInsertion }

    /// Delivery state is explicit because finalization depends on where the preedit
    /// actually lives. In particular, `markedFallback` must use the canonical marked-
    /// text commit path; treating every DirectInsertionAdapter as "already real text"
    /// loses that fallback composition on focus or mode changes.
    enum State: Equatable {
        case idle
        case directLive(range: NSRange, text: String)
        case markedFallback
    }

    private(set) var state: State = .idle

    /// `prepareForInput()` validates a direct-live range immediately before the
    /// composer runs. Remember that validation for the one synchronous delegate call
    /// it produces so normal typing pays for one read-back, not two.
    private var preparedLiveRange: NSRange?

    /// Clear live-preedit tracking. Called by the session whenever composition
    /// ends out-of-band (focus loss, mouse-click commit, secure passthrough). Also
    /// re-arms direct insertion: a clean finalize lets a host that momentarily
    /// returned a bad selectionRange try direct insertion again.
    override func resetPreeditTracking() {
        state = .idle
        preparedLiveRange = nil
        keyCommittedMarkedText = false
        endings &+= 1
    }

    /// How many times the composition has been ended from outside
    /// (`resetPreeditTracking`). A commit the host nests in a question about
    /// its caret ends it between that question and the write it was asked for.
    private var endings = 0

    override var showsSyllableAsMarkedText: Bool {
        state == .markedFallback
    }

    /// Marked fallback needs the host's own commit. A syllable written as real
    /// text is in the document already and is not inserted again — unless it
    /// is not written yet: a commit the host nests in the insert that ends the
    /// previous syllable comes before the next one is shown, and this adapter,
    /// which records each write before making it, holds nothing live then.
    override func commitEndedComposition(_ committed: String, shownAs preedit: String) {
        if showsSyllableAsMarkedText {
            super.commitEndedComposition(committed, shownAs: preedit)
        } else {
            var written = false
            if case let .directLive(_, text) = state {
                written = text == preedit
            }
            if !written {
                super.commitEndedComposition(committed, shownAs: preedit)
            }
        }
        resetPreeditTracking()
    }

    /// Whether the live preedit was written and the host shows it: its range
    /// still reads back as the preedit, with the caret right after it.
    var hostHoldsLivePreedit: Bool {
        guard case let .directLive(range, text) = state else { return false }
        return DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: client.selectedRange(),
            liveRange: range,
            actualSubstring: client.attributedSubstring(from: range)?.string,
            expectedText: text
        )
    }

    /// For a syllable none of which is in the document: from here it is shown
    /// and committed as marked text, as in a host with no usable caret, so that
    /// whatever ends it writes it rather than taking it to be there already.
    /// Real text is in the document already: nothing is written again.
    override func commitShownSyllable(_ syllable: String?) {
        if showsSyllableAsMarkedText {
            super.commitShownSyllable(syllable)
        } else {
            resetPreeditTracking()
        }
    }

    override func continueAsMarkedText() {
        state = .markedFallback
        preparedLiveRange = nil
    }

    /// Validate the identity of the real-text preedit before processing a new key.
    /// Both the stored document range and its contents must still match, and the
    /// selection must be the collapsed caret immediately after that exact range.
    ///
    /// Returns `true` when the caller must flush/reset the composer before handling
    /// the current key. The old real text is already committed in the document; the
    /// flush is engine-only and lets the current key begin a fresh composition.
    override func prepareForInput() -> Bool {
        keyCommittedMarkedText = false
        guard case let .directLive(range, text) = state else {
            preparedLiveRange = nil
            return false
        }

        guard DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: client.selectedRange(),
            liveRange: range,
            actualSubstring: client.attributedSubstring(from: range)?.string,
            expectedText: text
        ) else {
            state = .idle
            preparedLiveRange = nil
            DebugLogger.log("DirectInsertionAdapter: live range invalidated; committing existing real text and starting a new composition")
            return true
        }

        preparedLiveRange = range
        return false
    }

    private func renderMarkedFallback(
        _ text: String,
        replacing replacementRange: NSRange = NSRange(location: NSNotFound, length: NSNotFound)
    ) {
        let attributed = CFAttributedStringCreate(nil, text as CFString, preeditAttributes) as NSAttributedString
        client.setMarkedText(
            attributed,
            selectionRange: NSRange(location: text.utf16.count, length: 0),
            replacementRange: replacementRange
        )
    }

    /// Whether the live preedit still stands at `range`, the caret right after it.
    /// `prepareForInput()` has already checked it for the key being handled; any
    /// other caller asks the host again. Never overwrite a range we cannot prove.
    private func liveRangeHolds(_ range: NSRange, expectedText: String) -> Bool {
        if preparedLiveRange == range {
            preparedLiveRange = nil
            return true
        }
        return DirectInsertionPlanner.liveRegionIsVerified(
            selectionRange: client.selectedRange(),
            liveRange: range,
            actualSubstring: client.attributedSubstring(from: range)?.string,
            expectedText: expectedText
        )
    }

    /// Replace the exact stored live-preedit range (if any) with `text` as REAL text.
    /// `keepingLive` means the replacement remains a tracked live preedit.
    private func rewriteLivePreedit(with text: String, keepingLive: Bool) {
        let tStart = CFAbsoluteTimeGetCurrent()
        let replacementRange: NSRange

        switch state {
        case let .directLive(range, expectedText):
            guard liveRangeHolds(range, expectedText: expectedText) else {
                state = .idle
                rewriteLivePreedit(with: text, keepingLive: keepingLive)
                return
            }
            replacementRange = range

        case .idle:
            writeAtHostCaret(text, keepingLive: keepingLive)
            return

        case .markedFallback:
            if text.isEmpty { resetPreeditTracking() }
            renderMarkedFallback(text)
            return
        }

        // Before the write, not after: a commit the host nests in it reads the
        // state to know what is in the document (`InputSession.finalize`).
        if keepingLive, !text.isEmpty {
            state = .directLive(
                range: NSRange(location: replacementRange.location, length: text.utf16.count),
                text: text
            )
        } else {
            state = .idle
        }
        let tBeforeInsert = CFAbsoluteTimeGetCurrent()
        noteOwnOutput()
        client.insertText(text, replacementRange: replacementRange)
        let tEnd = CFAbsoluteTimeGetCurrent()

        // Instrumentation: surface a slow rewrite with a per-IPC breakdown so latency
        // ("렉") can be pinpointed. Only logs the slow ones to avoid spam.
        let totalMs = (tEnd - tStart) * 1000
        if totalMs > 8 {
            DebugLogger.log(String(
                format: "DirectInsert SLOW total=%.1fms insert=%.1fms len=%d",
                totalMs, (tEnd - tBeforeInsert) * 1000, keepingLive ? text.utf16.count : 0))
        }
    }

    /// Whether this host's reports have been seen to trail its document: a write
    /// of ours did not show in the answer that followed it. Such a host cannot be
    /// rewritten in place — every range computed from it points at text as it
    /// was — so its syllables are composed as marked text. Kept until the field
    /// may have changed (`resumePrecomposing`).
    private var hostReportsLag = false

    /// Set when the key being handled committed marked text in a host with
    /// Chromium's key handling. Its reports cannot show a syllable written after
    /// that until the key is done, so that syllable is marked too — without taking
    /// the host for one whose reports lag. Cleared by the next key.
    private var keyCommittedMarkedText = false

    // `hostMayDropEdits`: a write that does not show in the host's answer was
    // then dropped, not overtaken by a lagging report. `mayStillBeRetired`: a
    // syllable begun then is composed as marked text.

    /// Write `text` with nothing of ours live: at the caret the host has, not at
    /// one computed from its report. A report can trail the document (Chromium),
    /// and a range read from a stale one puts the text somewhere the user did not
    /// type. The report is still what the live preedit is tracked by, so it has
    /// to show the write: one read-back per syllable, not per key.
    private func writeAtHostCaret(_ text: String, keepingLive: Bool) {
        guard !text.isEmpty else { return }
        let atCaret = NSRange(location: NSNotFound, length: NSNotFound)
        guard keepingLive else {
            // A commit is final, so it is inserted, never shown as marked text:
            // in a host with no caret (Google Docs) the next mark replaced it.
            noteOwnOutput()
            client.insertText(text, replacementRange: atCaret)
            return
        }

        if keyCommittedMarkedText {
            state = .markedFallback
            preparedLiveRange = nil
            renderMarkedFallback(text)
            return
        }

        let endings = self.endings
        let selection = client.selectedRange()
        // A commit the host nested in the question has ended the syllable, and
        // written it: nothing is left to write here.
        guard endings == self.endings else { return }
        guard !hostReportsLag, !mayStillBeRetired,
              DirectInsertionPlanner.isUsableCollapsedSelection(selection) else {
            state = .markedFallback
            preparedLiveRange = nil
            renderMarkedFallback(text)
            DebugLogger.log("DirectInsertionAdapter: no trustworthy caret, or a controller IMK may yet retire; composing as marked text")
            return
        }
        let readsBack = hostReadsBack(before: selection)
        guard endings == self.endings else { return }
        guard readsBack else {
            state = .markedFallback
            preparedLiveRange = nil
            renderMarkedFallback(text)
            DebugLogger.log("DirectInsertionAdapter: \(bundleId) has not read its text back yet; composing as marked text")
            return
        }

        let written = State.directLive(range: NSRange(location: selection.location, length: text.utf16.count), text: text)
        state = written   // before the write, as in `rewriteLivePreedit`
        noteOwnOutput()
        client.insertText(text, replacementRange: atCaret)
        // A commit the host nested in the write has ended the composition.
        guard state == written, !hostHoldsLivePreedit else { return }
        if hostMayDropEdits {
            // Not in the document at all. As marked text it is simply sent again
            // once the host takes edits (`InputSession.resumeAfterHeldDeactivation`).
            continueAsMarkedText()
            DebugLogger.log("DirectInsertionAdapter: the host dropped the write while being deactivated; composing as marked text")
        } else {
            // In the document, where the user typed it, but not where the report
            // says. The next key's guard refuses the range and starts over.
            hostReportsLag = true
            DebugLogger.log("DirectInsertionAdapter: the host's report does not show the write; composing as marked text")
        }
    }

    /// Apps that have read back text in front of the caret in this process.
    private static let appsThatReadBack = OSAllocatedUnfairLock(initialState: Set<String>())

    /// Whether the host has shown it can read back what is in front of its caret.
    ///
    /// The live syllable is tracked by reading it back, and a write cannot be
    /// taken back: a terminal sends it to the shell at once. Ghostty answers
    /// (0,0) for the selection and nil for every substring, and ignores
    /// replacement ranges, so the caret looked usable and the first jamo typed
    /// went straight to the shell. So no real text is written into an app until
    /// it has read some back. At the start of a field there is nothing to read:
    /// the syllable there is marked, and once committed it reads back. That is
    /// remembered per app, so it costs one marked syllable per app, not per field.
    /// Hermes is exempt: it is on real text so that its send does not lose a
    /// marked syllable, and there a commit keeps the next syllable marked, so
    /// waiting for a read-back would leave its whole first word marked.
    private func hostReadsBack(before caret: NSRange) -> Bool {
        let bundleId = bundleId
        if ClientCompatibilityPolicy.prefersDirectInsertionForComposition(bundleId: bundleId) { return true }
        if Self.appsThatReadBack.withLock({ $0.contains(bundleId) }) { return true }
        guard caret.location > 0,
              let before = client.attributedSubstring(from: NSRange(location: caret.location - 1, length: 1))?.string,
              !before.isEmpty else { return false }
        // An app that gave no bundle ID cannot be told from another one.
        if !bundleId.isEmpty { Self.noteReadsBack(bundleId) }
        return true
    }

    /// Record that `bundleId` reads its text back.
    static func noteReadsBack(_ bundleId: String) {
        appsThatReadBack.withLock { _ = $0.insert(bundleId) }
    }

    override func resumePrecomposing() {
        super.resumePrecomposing()
        hostReportsLag = false
    }

    override func insertText(_ text: String) {
        if state == .markedFallback {
            super.insertText(text)   // base: NSNotFound auto-replaces marked text
            state = .idle
            preparedLiveRange = nil
            keyCommittedMarkedText = ClientCompatibilityPolicy.usesChromiumKeyHandling(bundleId: bundleId)
            return
        }
        guard !text.isEmpty else { return }
        // A finalized insert replaces the live preedit (if any) and becomes permanent.
        // This is also why a hard commit cannot double-insert: committing the live
        // syllable rewrites the same region it already occupies.
        rewriteLivePreedit(with: text, keepingLive: false)
    }

    override func setMarkedText(_ text: String) {
        // No marked text in direct insertion: render the preedit as real text in place.
        rewriteLivePreedit(with: text, keepingLive: true)
    }

    /// What Backspace leaves of the syllable. A host that hands the page the key
    /// anyway (`ClientCompatibilityPolicy.usesChromiumKeyHandling`) runs its own
    /// delete right after an in-place rewrite, so there it is marked over the real
    /// text instead: a key that leaves marked text reaches the page as "Process",
    /// which deletes nothing. The syllable stays marked until it ends; the next one
    /// is real text again.
    override func setMarkedTextAfterBackspace(_ text: String) {
        guard !text.isEmpty, state != .markedFallback,
              ClientCompatibilityPolicy.usesChromiumKeyHandling(bundleId: bundleId) else {
            return setMarkedText(text)
        }
        var replacementRange = NSRange(location: NSNotFound, length: NSNotFound)
        if case let .directLive(range, expectedText) = state,
           liveRangeHolds(range, expectedText: expectedText) {
            replacementRange = range
        }
        state = .markedFallback
        preparedLiveRange = nil
        renderMarkedFallback(text, replacing: replacementRange)
    }

    override func replaceTextBeforeCursor(length: Int, with text: String, verifying context: String) -> TextReplacementResult {
        // Committed-text edit (e.g. double-space period); no live preedit involved.
        state = .idle
        preparedLiveRange = nil
        return super.replaceTextBeforeCursor(length: length, with: text, verifying: context)
    }

    override func precomposeSyllableBeforeCursor(followsBackspace: Bool) {
        // Shortening committed text shifts every tracked range after it.
        state = .idle
        preparedLiveRange = nil
        super.precomposeSyllableBeforeCursor(followsBackspace: followsBackspace)
    }
}
