import Cocoa
import Testing
@testable import PriTypeCore
import PriTypeIMKHarness

/// A quick double space ends the sentence that stands before the caret, in
/// Korean mode as in English mode — also when the composer no longer knows
/// what stands there: after an arrow key, a click, a paste, text typed in the
/// other mode or in another field.
///
/// Until this suite Korean mode only knew the text it remembered typing
/// (`HangulComposer.localTextBuffer`), and everything that empties that memory
/// turned the period off until the next letter. `InputSequenceTests` found the
/// last case here, by checking the memory against the document after every step.
@Suite("Double space ends the sentence before the caret", .serialized)
@MainActor
struct DoubleSpacePeriodTests {
    /// Marked text, and the syllable written as real text: a Space after
    /// either finds nothing being composed.
    private func start(directInsertion: Bool) -> (IMKHarness, IMKHarness.Field, restore: () -> Void) {
        let config = ConfigurationManager.shared
        let saved = config.experimentalDirectInsertion
        config.experimentalDirectInsertion = directInsertion
        PriTypeInputController.resetSystemModeTracking()
        let harness = IMKHarness()
        let field = harness.makeField()
        // The harness's hosts keep a document and read it back.
        DirectInsertionAdapter.noteReadsBack(field.client.bundleID)
        harness.focus(field)
        return (harness, field, { harness.finish(); config.experimentalDirectInsertion = saved })
    }

    @Test("After arrow keys", arguments: [false, true])
    func afterArrowKeys(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.press(.left)
        harness.press(.right)
        harness.type("  ")
        #expect(field.client.text == "한국. ")
    }

    @Test("After a click that committed the syllable", arguments: [false, true])
    func afterAClickCommit(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.click()
        harness.type("  ")
        #expect(field.client.text == "한국. ")
    }

    @Test("After pasted text", arguments: [false, true])
    func afterAPaste(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한"))
        harness.keyDown(keyCode: 9, characters: "v", modifiers: .command)
        field.client.insertText("국", replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.type("  ")
        #expect(field.client.text == "한국. ")
    }

    @Test("After text typed in English mode", arguments: [false, true])
    func afterEnglishText(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.toggle()
        harness.type("abc")
        harness.toggle()
        harness.type("  ")
        #expect(field.client.text == "abc. ")
    }

    @Test("After typing in another app and coming back", arguments: [false, true])
    func afterTypingElsewhere(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        let other = harness.makeField(bundleID: "com.pritype.other")
        DirectInsertionAdapter.noteReadsBack(other.client.bundleID)
        harness.focus(other)
        harness.type("rk")
        harness.focus(field)
        harness.type("  ")
        #expect(field.client.text == "한국. ")
        #expect(other.client.text == "가")
    }

    @Test("In another field behind the same client, for that field's sentence", arguments: [false, true])
    func inAnotherFieldOfOneClient(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "학교"))
        // The same controller and client, activated again with another field
        // in front: back in the app, by a click into another field of the page.
        field.controller.deactivateServer(field.client)
        field.client.showOtherField("가나")
        harness.focus(field)
        harness.type("  ")
        #expect(field.client.text == "가나. ", "not kept from ending by 학교, typed in the field before")
        #expect(PriTypeInputController.sharedComposer.localTextBuffer.isEmpty,
                "what was typed in the other field is not remembered for this one")
    }

    // MARK: What stays a space

    @Test("The first space after text the composer did not write is the app's to type", arguments: [false, true])
    func firstSpaceIsTheApps(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.press(.left)
        harness.press(.right)
        field.client.clearLog()
        field.client.resetQueryCounts()
        #expect(!harness.press(.space), "passed on, as a Space outside any text must be")
        #expect(field.client.calls.allSatisfy { if case .host = $0 { return true } else { return false } },
                "and nothing written for it: \(field.client.calls)")
        #expect(field.client.selectionQueries == 0 && field.client.substringQueries == 0,
                "nor asked: only a quick second space reads the host")
    }

    @Test("Not after punctuation, a space or nothing", arguments: [false, true])
    func notAfterPunctuation(directInsertion: Bool) {
        for (text, expected) in [("한.", "한.  "), ("한 ", "한   "), ("", "  ")] {
            let (harness, field, restore) = start(directInsertion: directInsertion)
            defer { restore() }
            field.client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
            harness.type("  ")
            #expect(field.client.text == expected)
        }
    }

    @Test("Mid-text, the space before the caret is the one replaced", arguments: [false, true])
    func midText(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        field.client.insertText("가나", replacementRange: NSRange(location: NSNotFound, length: 0))
        field.client.placeCaret(at: 1)
        harness.type("  ")
        #expect(field.client.text == "가. 나")
    }

    /// Marked text only: real text is not written into a field that reads
    /// nothing back (`DirectInsertionAdapter.hostReadsBack`).
    @Test("A host that shows none of its text gets both spaces")
    func hostThatHidesItsText() {
        let (harness, field, restore) = start(directInsertion: false)
        defer { restore() }
        field.client.hidesText = true
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.press(.left)
        harness.press(.right)
        harness.type("  ")
        #expect(field.client.text == "한국  ")
    }

    @Test("A shortcut between two spaces keeps them two spaces", arguments: [false, true])
    func shortcutBetweenTheSpaces(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "나 가"))
        harness.press(.space)
        // ⌥←: the caret goes back before 가, with 나 and a space before it.
        harness.press(.left, modifiers: .option)
        field.client.placeCaret(at: 2)
        harness.press(.space)
        #expect(field.client.text == "나  가 ", "the second space did not follow the first")
    }

    @Test("A Space with ⌃, ⌥ or ⌘ between two spaces keeps them two spaces",
          arguments: [false, true], [NSEvent.ModifierFlags.control, .option, .command])
    func modifiedSpaceBetweenTheSpaces(directInsertion: Bool, modifier: NSEvent.ModifierFlags) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.press(.space)
        harness.press(.space, modifiers: modifier)
        harness.press(.space)
        #expect(field.client.text == "한국  ")
    }

    @Test("A Space with ⌃, ⌥ or ⌘ is not the first of a pair either",
          arguments: [NSEvent.ModifierFlags.control, .option, .command])
    func modifiedSpaceBeforeASpace(modifier: NSEvent.ModifierFlags) {
        let (harness, field, restore) = start(directInsertion: false)
        defer { restore() }
        field.client.insertText("한 ", replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.press(.space, modifiers: modifier)
        harness.press(.space)
        #expect(field.client.text == "한  ", "the space before the caret was typed before the shortcut")
    }

    @Test("A Return between two spaces keeps them two spaces", arguments: [false, true])
    func returnBetweenTheSpaces(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한"))
        harness.press(.space)
        harness.press(.return)
        // The caret back after 한 and its space, as an Undo of the Return leaves it.
        field.client.placeCaret(at: 2)
        harness.press(.space)
        #expect(field.client.text == "한  \n")
    }

    @Test("The Hanja key between two spaces keeps them two spaces", arguments: [false, true])
    func hanjaKeyBetweenTheSpaces(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.press(.left)
        harness.press(.right)
        harness.press(.space)
        harness.pressHanjaKey()
        harness.candidates.dismiss()
        harness.press(.space)
        #expect(field.client.text == "한국  ")
    }

    /// A Space held down, as the keyboard repeats it.
    private func repeatSpace(_ harness: IMKHarness, in field: IMKHarness.Field) {
        let press = harness.makeEvent(for: .space)
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: press.timestamp,
            windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: true, keyCode: press.keyCode)!
        field.client.keyDownWillReachInputMethod()
        let handled = field.controller.handle(event, client: field.client)
        field.client.finishKeyDown(event, handledByInputMethod: handled)
    }

    @Test("A Space held down types spaces, after text typed here", arguments: [false, true])
    func heldSpaceAfterTypedText(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.press(.space)
        for _ in 0..<3 { repeatSpace(harness, in: field) }
        #expect(field.client.text == "한국    ")
    }

    @Test("A Space pressed right after one that was held is the first of a pair, not the second",
          arguments: [false, true])
    func pressAfterAHeldSpace(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        field.client.insertText("한", replacementRange: NSRange(location: NSNotFound, length: 0))
        // The key was already down when the field got focus: its repeats arrive, its press did not.
        repeatSpace(harness, in: field)
        harness.press(.space)
        #expect(field.client.text == "한  ")
    }

    @Test("A double space right after coming back to a field still ends the sentence", arguments: [false, true])
    func rightAfterComingBack(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.blur()
        harness.focus(field)
        harness.type("  ")
        #expect(field.client.text == "한국. ")
    }

    @Test("A Space held down types spaces and asks the host nothing, after text the composer did not write",
          arguments: [false, true])
    func heldSpaceAfterOtherText(directInsertion: Bool) {
        let (harness, field, restore) = start(directInsertion: directInsertion)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.press(.left)
        harness.press(.right)
        harness.press(.space)
        field.client.resetQueryCounts()
        for _ in 0..<3 { repeatSpace(harness, in: field) }
        #expect(field.client.text == "한국    ")
        #expect(field.client.selectionQueries == 0 && field.client.substringQueries == 0,
                "a page scrolled by a held Space is not read on every repeat")
    }
}
