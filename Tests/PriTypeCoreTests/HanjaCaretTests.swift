import Cocoa
import Testing
@testable import PriTypeCore
import PriTypeIMKHarness

/// A Hanja lookup is for the word at the caret of the field in front, and a
/// candidate replaces that word where it stands.
///
/// The first cases were found by `InputSequenceTests`' Hanja run, which types
/// dictionary words and moves the caret, the field and the host's answers
/// around a lookup: each is the shortest sequence that showed its defect. The
/// rest pin what was decided about the remembered word: where it is kept,
/// when it starts over, and what that costs.
@Suite("Hanja at the caret", .serialized)
@MainActor
struct HanjaCaretTests {
    private func start(directInsertion: Bool = false) -> (IMKHarness, IMKHarness.Field, restore: () -> Void) {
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

    /// The app is left and come back to by a click into another field of the
    /// same web page: one controller and client stand for both fields, and
    /// IMK deactivates and activates them. (Moving between two fields inside
    /// the page activates nothing, and with nothing marked says nothing.)
    private func switchField(_ harness: IMKHarness, _ field: IMKHarness.Field, to text: String) {
        field.controller.deactivateServer(field.client)
        field.client.showOtherField(text)
        harness.focus(field)
    }

    // MARK: Direct insertion: the syllable written as real text

    @Test("A click away from a syllable written as real text ends it before a lookup")
    func lookupAfterTheCaretLeftRealText() {
        let (harness, field, restore) = start(directInsertion: true)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "가수"))
        #expect(field.client.markedText == nil, "real text, not marked")
        // With nothing marked, IMK reports no click.
        field.client.placeCaret(at: 0)
        harness.pressHanjaKey()
        #expect(!harness.candidates.isVisible, "nothing stands before the caret")
        #expect(field.client.text == "가수")
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
    }

    @Test("A lookup after the caret left real text reads the word now before the caret")
    func lookupReadsTheWordAtTheNewCaret() throws {
        let (harness, field, restore) = start(directInsertion: true)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국 수"))
        field.client.placeCaret(at: 2)
        harness.pressHanjaKey()
        let offered = try #require(harness.candidates.entries.first)
        #expect(offered.hangul == "한국", "not 수, the syllable the caret left")
        harness.candidates.choose(1)
        #expect(field.client.text == offered.hanja + " 수")
    }

    @Test("A syllable written as real text is not written again when its candidate's host stops naming a caret")
    func choiceAfterTheHostStoppedNamingItsCaret() throws {
        let (harness, field, restore) = start(directInsertion: true)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.pressHanjaKey()
        let offered = try #require(harness.candidates.entries.first)
        #expect(offered.hangul == "한국")
        field.client.select(NSRange(location: NSNotFound, length: 0))
        harness.candidates.choose(1)
        // The word the candidates were for can no longer be found: nothing is
        // replaced, and nothing typed in its place.
        #expect(field.client.text == "한국", "not 한국국")
    }

    @Test("A caret that has left a syllable written as real text is not followed by a read of the place it left")
    func noReadWhereTheCaretLeft() {
        let (harness, field, restore) = start(directInsertion: true)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "가 수"))
        // The client now fronts other text, with the caret at its start:
        // the offsets of 수 name something else there.
        field.client.showOtherField("abcdef")
        field.client.placeCaret(at: 0)
        field.client.resetQueryCounts()
        #expect(field.controller.validateLiveText() == false)
        #expect(field.client.substringQueries == 0, "the caret alone says the syllable is not before it")
    }

    @Test("A candidate for a syllable written as real text replaces it in place")
    func choiceReplacesRealText() throws {
        let (harness, field, restore) = start(directInsertion: true)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "가 수"))
        harness.pressHanjaKey()
        let offered = try #require(harness.candidates.entries.first)
        #expect(offered.hangul == "수")
        harness.candidates.choose(1)
        #expect(field.client.text == "가 " + offered.hanja)
    }

    @Test("A candidate chosen after its client moved to another field overwrites nothing there")
    func choiceAfterTheClientMovedToAnotherField() {
        let (harness, field, restore) = start(directInsertion: true)
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한"))
        harness.pressHanjaKey()
        #expect(harness.candidates.isVisible)
        // A key the candidates take: it checked the syllable, and wrote nothing.
        harness.press(.down)
        #expect(harness.candidates.isVisible)
        // The client now fronts another field, and nothing says so.
        field.client.showOtherField("abc")
        harness.candidates.choose(1)
        #expect(field.client.text == "abc", "the check made for the key does not vouch for the choice")
    }

    // MARK: Candidates closed without a choice

    /// Closing the candidates commits the syllable they kept, as a key would:
    /// it ends nothing else. What the adapter has learned of its host stays.
    @Test("In Hermes, a letter that closes the candidates leaves the next words real text")
    func letterClosingCandidatesInHermes() {
        let config = ConfigurationManager.shared
        let saved = config.experimentalDirectInsertion
        config.experimentalDirectInsertion = false   // Hermes is on real text by policy
        PriTypeInputController.resetSystemModeTracking()
        let harness = IMKHarness()
        defer { harness.finish(); config.experimentalDirectInsertion = saved }
        let field = harness.makeField(bundleID: "com.nousresearch.hermes")
        field.client.usesChromiumKeyHandling = true
        harness.focus(field)

        harness.type(Dubeolsik.keys(for: "한"))
        harness.press(.backspace)   // 하, marked: the page gets this key too
        #expect(field.client.markedText == "하")
        harness.pressHanjaKey()
        #expect(harness.candidates.isVisible)
        harness.type("sk")          // ㄴ closes the candidates and commits 하
        #expect(field.client.text == "하나")
        harness.type(" ")
        harness.type(Dubeolsik.keys(for: "가"))
        #expect(field.client.markedText == nil, "a report that trailed one key is not a host whose reports lag")
        #expect(field.client.text == "하나 가")
    }

    @Test("Closing the candidates does not forget that the host's reports lag")
    func closingCandidatesInALaggingHost() {
        let (harness, field, restore) = start(directInsertion: true)
        defer { restore() }
        field.client.freezeReports = true
        harness.type(" ")
        harness.type(Dubeolsik.keys(for: "가"))
        harness.type(" ")
        harness.type(Dubeolsik.keys(for: "한"))
        #expect(field.client.markedText == "한", "composed as marked text: the host's reports trail its text")
        harness.pressHanjaKey()
        harness.press(.escape)
        field.client.clearLog()
        harness.type(Dubeolsik.keys(for: "가"))
        #expect(field.client.markedText == "가", "still marked, in one syllable: \(field.client.calls)")
    }

    // MARK: Another field behind the same client

    @Test("A word is not joined across two fields of one client")
    func wordAcrossFieldsOfOneClient() {
        let (harness, field, restore) = start()
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "강"))
        switchField(harness, field, to: "")
        harness.type(Dubeolsik.keys(for: "수"))
        harness.pressHanjaKey()
        #expect(harness.candidates.isVisible)
        #expect(harness.candidates.entries.allSatisfy { $0.hangul == "수" },
                "강 was typed in the other field: \(harness.candidates.entries.map(\.hangul))")
    }

    @Test("A key that arrives with another client, through the same controller, starts a new word")
    func keyFromAnotherClientThroughOneController() {
        let (harness, field, restore) = start()
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한"))
        // No activation says the field changed: the key itself names another
        // client (`PriTypeInputController.ensureSession`).
        let other = FakeTextClient(bundleID: field.client.bundleID)
        for key in Dubeolsik.keys(for: "국") {
            _ = field.controller.handle(harness.makeEvent(typing: key), client: other)
        }
        #expect(field.client.text == "한")
        harness.pressHanjaKey()
        #expect(harness.candidates.isVisible)
        #expect(harness.candidates.entries.allSatisfy { $0.hangul == "국" },
                "한 was typed into the other client: \(harness.candidates.entries.map(\.hangul))")
    }

    @Test("A field left and come back to still offers its word, with no key typed since")
    func lookupBackInTheSameField() throws {
        let (harness, field, restore) = start()
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.blur()
        harness.focus(field)
        harness.pressHanjaKey()
        let offered = try #require(harness.candidates.entries.first)
        #expect(offered.hangul == "한국")
        harness.candidates.choose(1)
        #expect(field.client.text == offered.hanja)
    }

    @Test("A controller IMK made anew for the same field still offers its word")
    func lookupThroughANewControllerOfTheSameClient() throws {
        let (harness, field, restore) = start()
        defer { restore() }
        field.client.hidesText = true
        harness.type(Dubeolsik.keys(for: "한국"))
        // What was typed is remembered by client, not by controller or
        // session: a session is made anew on every reactivation, and the word
        // must outlive it. A client handed to another controller is the same
        // case taken further. (The 2026-11-30 recording showed none: there
        // each controller kept its own client.)
        let renewed = PriTypeInputController(server: nil, delegate: nil, client: nil)!
        field.controller.deactivateServer(field.client)
        renewed.activateServer(field.client)
        defer { renewed.deactivateServer(field.client) }
        harness.pressHanjaKey()
        #expect(harness.candidates.entries.first?.hangul == "한국")
    }

    @Test("A word carried on after its field was left and come back to is looked up from there on")
    func wordCarriedOnAfterComingBack() {
        let (harness, field, restore) = start()
        defer { restore() }
        harness.type(Dubeolsik.keys(for: "한"))
        harness.blur()
        harness.focus(field)
        harness.type(Dubeolsik.keys(for: "국"))
        harness.pressHanjaKey()
        // The price of not joining two fields of one client: nothing tells
        // this field from another one behind the same client.
        #expect(harness.candidates.isVisible)
        #expect(harness.candidates.entries.allSatisfy { $0.hangul == "국" })
    }

    @Test("A field that reads no text back still offers its word after it was left and come back to")
    func lookupBackInAFieldThatHidesItsText() throws {
        let (harness, field, restore) = start()
        defer { restore() }
        field.client.hidesText = true
        harness.type(Dubeolsik.keys(for: "한국"))
        harness.blur()
        harness.focus(field)
        harness.pressHanjaKey()
        #expect(harness.candidates.entries.first?.hangul == "한국", "from what was typed: the host shows nothing")
    }
}
