import Cocoa
import Testing
@testable import PriTypeCore

/// Regressions for the composer defects found in the 2026-11-29 review of the
/// 두벌식 engine and the composer around it.
@Suite("Review fixes 2026-11-29")
struct ComposerReviewFixTests {
    /// The German layout's ^ key, a dead key.
    private static let deadCircumflexKey: UInt16 = 10

    private func makeComposer() -> (HangulComposer, MockComposerDelegate) {
        (HangulComposer(configuration: MockConfiguration()), MockComposerDelegate())
    }

    @discardableResult
    private func press(_ composer: HangulComposer, _ delegate: HangulComposerDelegate,
                       _ characters: String, _ keyCode: UInt16) -> Bool {
        composer.handle(TestEventFactory.keyEvent(char: characters, keyCode: keyCode)!, delegate: delegate)
    }

    private func typeGa(_ composer: HangulComposer, _ delegate: HangulComposerDelegate) {
        press(composer, delegate, "r", 15)
        press(composer, delegate, "k", 40)
    }

    // MARK: Dead keys

    @Test("A dead accent typed with Space is the accent, not a space")
    func deadAccentOnSpace() {
        let (composer, delegate) = makeComposer()
        typeGa(composer, delegate)
        #expect(press(composer, delegate, "^", KeyCode.space))
        #expect(delegate.insertedTexts == ["가", "^"])
    }

    @Test("A non-ASCII dead accent typed with Space is the host's, after the syllable")
    func nonASCIIDeadAccentOnSpace() {
        let (composer, delegate) = makeComposer()
        typeGa(composer, delegate)
        #expect(!press(composer, delegate, "\u{B4}", KeyCode.space))
        #expect(delegate.insertedTexts == ["가"])
        #expect(!composer.hasActiveComposition)
    }

    @Test("A dead key ends the syllable before its accent comes")
    func deadKeyEndsSyllable() {
        let (composer, delegate) = makeComposer()
        typeGa(composer, delegate)
        #expect(!press(composer, delegate, "", Self.deadCircumflexKey))
        #expect(delegate.insertedTexts == ["가"])
        #expect(!composer.hasActiveComposition)
    }

    @Test("A Space after AZERTY's ^ key, read as [, is a space and not the accent it armed")
    func spaceAfterDisplacedDeadKey() {
        let (composer, delegate) = makeComposer()
        composer.assumeLatinLayout(lettersTypingOtherwise: [46])   // AZERTY: M types a comma
        #expect(press(composer, delegate, "", 33))
        #expect(press(composer, delegate, "^", KeyCode.space))
        #expect(delegate.insertedTexts == ["[", " "], "not [^")
    }

    @Test("A dead accent between two spaces makes no period")
    func deadAccentBetweenSpaces() {
        let (composer, delegate) = makeComposer()
        typeGa(composer, delegate)
        press(composer, delegate, " ", KeyCode.space)
        press(composer, delegate, "", Self.deadCircumflexKey)
        press(composer, delegate, "^", KeyCode.space)
        #expect(delegate.insertedTexts == ["가", " ", "^"])
        #expect(delegate.verifiedContexts.isEmpty, "no period was attempted")
    }

    // MARK: Keys without characters

    @Test("A Backspace that carries no characters still takes a jamo")
    func backspaceWithoutCharacters() {
        let (composer, delegate) = makeComposer()
        typeGa(composer, delegate)
        #expect(press(composer, delegate, "", KeyCode.backspace))
        #expect(delegate.markedText == "ㄱ")
    }

    // MARK: Lookup buffer

    @Test("Flushing the syllable keeps the word typed before it for a Hanja lookup")
    func flushKeepsWord() {
        let (composer, delegate) = makeComposer()
        for (characters, keyCode): (String, UInt16) in [("g", 5), ("k", 40), ("s", 1), ("r", 15), ("n", 45), ("r", 15)] {
            press(composer, delegate, characters, keyCode)
        }
        #expect(composer.localTextBuffer == "한")
        #expect(composer.flushCommitString() == "국")
        #expect(composer.localTextBuffer == "한국", "not 국")
    }

    @Test("Escape keeps what was typed before the cancelled syllable")
    func escapeKeepsBuffer() {
        let (composer, delegate) = makeComposer()
        for (characters, keyCode): (String, UInt16) in [("g", 5), ("k", 40), ("s", 1), ("r", 15)] {
            press(composer, delegate, characters, keyCode)
        }
        #expect(press(composer, delegate, "\u{1B}", KeyCode.escape))
        #expect(composer.localTextBuffer == "한")
        press(composer, delegate, " ", KeyCode.space)
        press(composer, delegate, " ", KeyCode.space)
        #expect(delegate.fullText == "한. ", "the double-space period still applies")
    }

    // MARK: Finder's desktop

    @Test("Backspace on Finder's desktop drops the last jamo without typing it")
    func immediateModeLastJamo() {
        let composer = HangulComposer(configuration: MockConfiguration())
        let client = FakeIMKTextInput()
        let adapter = ImmediateModeAdapter(client: client, bundleId: "com.apple.finder")
        press(composer, adapter, "r", 15)
        #expect(press(composer, adapter, "\u{7F}", KeyCode.backspace), "nothing reached the host to delete")
        #expect(client.insertCalls.isEmpty)
        #expect(!composer.hasActiveComposition)
    }
}
