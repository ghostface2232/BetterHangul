import Cocoa
import Testing
@testable import PriTypeCore
import PriTypeIMKHarness

/// IMK delivering `deactivateServer`/`activateServer` while `handle()` is inside a
/// synchronous call into the host. Observed on macOS 27 (2026-09-24): a key typed
/// right after clicking into TextEdit got both nested inside `insertText("한")`,
/// and 한글 came out as 한ㅡㄹ.
@Suite("Re-entrant IMK lifecycle calls", .serialized)
@MainActor
struct ReentrantLifecycleTests {
    private func start(bundleID: String = "com.pritype.imk-harness") -> (IMKHarness, IMKHarness.Field) {
        PriTypeInputController.resetSystemModeTracking()
        let harness = IMKHarness()
        let field = harness.makeField(bundleID: bundleID)
        // The harness's hosts keep a document and read it back.
        DirectInsertionAdapter.noteReadsBack(bundleID)
        harness.focus(field)
        return (harness, field)
    }

    @Test("A deactivation and reactivation nested in the commit keep the next jamo")
    func churnInsideCommit() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gks")
        harness.churnFocus(of: field, during: .insertText)
        harness.type("rmf")
        #expect(field.client.text == "한글", "not 한ㅡㄹ")
        #expect(field.client.markedText == "글")
        #expect(!field.client.calls.contains { if case .dropped = $0 { return true } else { return false } },
                "nothing is sent while the host is not taking edits")
    }

    @Test("A reactivation that arrives after the key marks the syllable the host dropped")
    func reactivationAfterKey() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gks")
        harness.churnFocus(of: field, during: .insertText, nestedActivation: false)
        harness.type("r")
        #expect(field.client.calls.last == .dropped("ㄱ"), "the host was not taking edits")
        #expect(field.client.text == "한")
        harness.completeActivation(field)
        #expect(field.client.markedText == "ㄱ")
        harness.type("mf")
        #expect(field.client.text == "한글")
    }

    @Test("A key for the same field before any reactivation carries on the composition")
    func keyBeforeReactivation() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gks")
        harness.churnFocus(of: field, during: .insertText, nestedActivation: false)
        harness.type("r")
        field.client.ignoresEdits = false   // the host is back, IMK never says so
        harness.type("mf")
        #expect(field.client.text == "한글")
        #expect(field.client.markedText == "글")
    }

    @Test("With no reactivation, the held deactivation commits the syllable the host still shows")
    func heldDeactivationTimesOut() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gks")
        harness.churnFocus(of: field, during: .insertText, nestedActivation: false, dropsEdits: false)
        harness.type("r")
        #expect(field.client.markedText == "ㄱ")
        harness.runDeferredDeactivations()
        #expect(field.client.text == "한ㄱ")
        #expect(field.client.markedText == nil)
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
    }

    @Test("A syllable the host kept on resigning is not committed a second time")
    func heldDeactivationHostKeptSyllable() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gk")
        harness.churnFocus(of: field, during: .setMarkedText, nestedActivation: false)
        harness.type("s")                  // 한 is marked, then focus really leaves
        field.client.unmarkText()          // the host resigns, keeping it as text
        field.client.ignoresEdits = false  // a duplicate would now land
        field.client.clearLog()
        harness.runDeferredDeactivations()
        #expect(field.client.text == "한", "not 한한")
        #expect(field.client.calls.isEmpty)
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
    }

    /// What can end a composition while its deactivation is still held.
    enum Ending: CaseIterable { case toggle, click, command, systemMode }

    @Test("Ending the composition while its deactivation is held does not retype a syllable the host kept",
          arguments: Ending.allCases)
    func endingDuringHeldDeactivation(_ ending: Ending) {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gk")
        harness.churnFocus(of: field, during: .setMarkedText, nestedActivation: false)
        harness.type("s")                  // 한 is marked, its deactivation held
        field.client.unmarkText()          // the host resigns, keeping it as text
        field.client.ignoresEdits = false  // a duplicate would now land
        switch ending {
        case .toggle: harness.toggle()
        case .click: harness.click()
        case .command: harness.pressCommand()
        case .systemMode: harness.systemSelects(.english)
        }
        #expect(field.client.text == "한", "not 한한")
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
    }

    @Test("Ending the composition while its deactivation is held leaves another field alone")
    func endingDuringHeldDeactivationInAnotherField() {
        let (harness, field) = start()
        defer { harness.finish() }
        field.client.insertText("메모 ", replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.type("gks")
        harness.churnFocus(of: field, during: .insertText, nestedActivation: false)
        harness.type("r")                  // 한 commits into 메모; ㄱ's deactivation is held
        field.client.ignoresEdits = false
        field.client.showOtherField("검색")
        harness.toggle()
        #expect(field.client.text == "검색", "the ㄱ typed in 메모 stays out of 검색")
    }

    @Test("A click commit nested in the mark is not repeated once the host unmarks it")
    func commitNestedInMark() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gk")
        field.client.onNext(.setMarkedText) {
            field.controller.commitComposition(field.client)
            field.client.unmarkText()      // the host ends its own composition after asking
        }
        harness.type("s")
        #expect(field.client.text == "한", "not 한한")
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
    }

    @Test("A click commit nested in a syllable's commit does not mark the next syllable again")
    func commitNestedInInsertAtSyllableBoundary() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gks")
        field.client.onNext(.insertText) {
            field.controller.commitComposition(field.client)
        }
        harness.type("r")                  // 한 commits, and the click commits the ㄱ
        #expect(field.client.text == "한ㄱ", "not 한ㄱㄱ")
        #expect(field.client.markedText == nil)
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
    }

    @Test("A click commit nested in a typed character's insert leaves the lookup buffer cleared")
    func commitNestedInCharacterInsert() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("rk ")
        field.client.onNext(.insertText) {
            field.controller.commitComposition(field.client)
        }
        harness.type("1")
        #expect(PriTypeInputController.sharedComposer.localTextBuffer.isEmpty, "not 1")
    }

    @Test("A click commit nested in the double-space period leaves the lookup buffer cleared")
    func commitNestedInPeriod() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("rk ")
        field.client.onNext(.insertText) {
            field.controller.commitComposition(field.client)
        }
        harness.type(" ")
        #expect(field.client.text == "가. ")
        #expect(PriTypeInputController.sharedComposer.localTextBuffer.isEmpty, "not 가. from the copy taken before")
    }

    @Test("A click commit nested in a syllable's commit writes the next syllable (direct insertion)")
    func commitNestedInInsertAtSyllableBoundaryDirectInsertion() {
        let (harness, field) = start(bundleID: "com.nousresearch.hermes")
        defer { harness.finish() }
        harness.type("gks")
        field.client.onNext(.insertText) {
            field.controller.commitComposition(field.client)
        }
        harness.type("r")                  // the ㄱ is not written yet when the click commits it
        #expect(field.client.text == "한ㄱ", "not 한")
        harness.type("k")
        #expect(field.client.text == "한ㄱㅏ", "the ㄱ is committed, not taken over by the next key")
    }

    @Test("A click commit nested in a syllable's rewrite does not write it again (direct insertion)")
    func commitNestedInRewriteDirectInsertion() {
        let (harness, field) = start(bundleID: "com.nousresearch.hermes")
        defer { harness.finish() }
        harness.type("r")
        field.client.onNext(.insertText) {
            field.controller.commitComposition(field.client)
        }
        harness.type("k")                  // ㄱ is rewritten as 가, and the click commits it
        #expect(field.client.text == "가", "not 가가")
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
        harness.type("s")
        #expect(field.client.text == "가ㄴ", "the next key starts anew")
    }

    @Test("A click commit nested in the commit of a lone jamo writes the next one (direct insertion)")
    func commitNestedInLoneJamoCommitDirectInsertion() {
        let (harness, field) = start(bundleID: "com.nousresearch.hermes")
        defer { harness.finish() }
        harness.type("r")
        field.client.onNext(.insertText) {
            field.controller.commitComposition(field.client)
        }
        harness.type("r")                  // ㄱ commits, and the click commits the second ㄱ
        #expect(field.client.text == "ㄱㄱ", "the same text as the live one is not taken as written")
    }

    /// How a held deactivation that arrived before its key composed gets settled.
    enum Settling: CaseIterable { case toggle, timeout, nextKey }

    @Test("A deactivation that arrives before the key composes follows the key's own commit",
          arguments: Settling.allCases)
    func heldBeforeTheKeyComposes(_ settling: Settling) {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gks")                                  // 한
        field.client.reportsGlobalSecureInput = true         // the next key asks for the attributes
        harness.churnFocus(of: field, during: .validAttributes, nestedActivation: false, dropsEdits: false)
        harness.type("r")                                    // 한 commits; ㄱ is marked one place on
        #expect(field.client.attributeQueries > 0, "the deactivation arrived inside the analysis")
        #expect(field.client.markedText == "ㄱ")
        switch settling {
        case .toggle: harness.toggle()
        case .timeout: harness.runDeferredDeactivations()
        case .nextKey: harness.type("k")
        }
        // The ㄱ sits where this key's own commit moved it, not in another field.
        #expect(field.client.text == (settling == .nextKey ? "한가" : "한ㄱ"))
        // And the settling did its work: committed, or still composing with the next key.
        #expect(field.client.markedText == (settling == .nextKey ? "가" : nil))
        #expect(PriTypeInputController.sharedComposer.hasActiveComposition == (settling == .nextKey))
    }

    @Test("A field switch that arrives before the key composes leaves the old syllable out of the new field")
    func fieldSwitchBeforeTheKeyComposes() {
        let (harness, field) = start()
        defer { harness.finish() }
        field.client.insertText("메모 ", replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.type("rk")                                   // 가, in 메모
        field.client.reportsGlobalSecureInput = true         // the next key asks for the attributes
        harness.switchField(of: field, to: "검색", during: .validAttributes)
        harness.type("s")                                    // the key belongs to 검색 by now
        #expect(field.client.attributeQueries > 0, "the switch arrived inside the analysis")
        #expect(field.client.text == "검색ㄴ", "not 검색간 from the 가 typed in 메모")
        #expect(field.client.markedText == "ㄴ")
    }

    @Test("A syllable begun by a key whose writes the host dropped is shown again, not taken for another field's")
    func droppedWritesOfAKeyHeldBeforeItComposed() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gks")                                  // 한
        field.client.reportsGlobalSecureInput = true         // the next key asks for the attributes
        harness.churnFocus(of: field, during: .validAttributes, nestedActivation: false)
        harness.type("r")                                    // the host takes neither the commit nor the ㄱ
        harness.completeActivation(field)
        #expect(field.client.markedText == "ㄱ", "the field is the same one; the ㄱ is its")
        #expect(PriTypeInputController.sharedComposer.hasActiveComposition)
    }

    @Test("A syllable the host commits itself after a deactivation held before the key is not typed twice")
    func hostCommitsAfterHeldBeforeTheKey() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("gk")                                   // 하
        field.client.reportsGlobalSecureInput = true         // the next key asks for the attributes
        harness.churnFocus(of: field, during: .validAttributes, nestedActivation: false, dropsEdits: false)
        field.client.onNext(.setMarkedText) { field.client.unmarkText() }
        harness.type("s")                                    // 한 is marked; the host resigns, keeping it
        harness.runDeferredDeactivations()
        #expect(field.client.text == "한", "not 한한")
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
    }

    @Test("Under direct insertion, a toggle in the key a deactivation arrived in keeps the deactivation held")
    func toggleInTheKeyOfAHeldDeactivation() {
        let (harness, field) = start(bundleID: "com.nousresearch.hermes")
        defer { harness.finish() }
        harness.toggle()                                     // English
        field.client.reportsGlobalSecureInput = true
        harness.churnFocus(of: field, during: .validAttributes, nestedActivation: false)
        harness.toggleFromKeyMonitor()                       // Korean, applied by the next key
        harness.type("r")                                    // the host is not taking edits
        harness.completeActivation(field)
        harness.type("k")
        #expect(field.client.text == "가", "not ㅏ: the ㄱ the host dropped is sent again")
    }

    @Test("A syllable a resigned host dropped does not follow focus to the next field")
    func heldDeactivationHostDroppedSyllable() {
        let (harness, first) = start()
        defer { harness.finish() }
        harness.type("gks")
        harness.churnFocus(of: first, during: .insertText, nestedActivation: false)
        harness.type("r")                  // the host takes no edits from here on
        harness.runDeferredDeactivations()
        // Nothing reaches a host that stopped taking edits when the deactivation
        // arrived; a prompt commit would have been dropped the same way.
        #expect(first.client.text == "한")
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
        let second = harness.makeField(bundleID: "com.pritype.imk-harness.other")
        harness.activateAhead(second)
        harness.type("rk")
        #expect(second.client.text == "가")
    }

    @Test("A field switch behind the same client leaves the old composition out of the new field")
    func fieldSwitchBehindSameClient() {
        let (harness, field) = start()
        defer { harness.finish() }
        field.client.insertText("메모 ", replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.type("gks")
        harness.switchField(of: field, to: "검색", during: .insertText)
        harness.type("r")                  // 한 commits into 메모, then focus moves
        #expect(field.client.text == "검색", "the ㄱ typed in 메모 stays out of 검색")
        #expect(field.client.markedText == nil)
        #expect(!PriTypeInputController.sharedComposer.hasActiveComposition)
        harness.type("rk")
        #expect(field.client.text == "검색가")
    }

    @Test("A field switch behind the same client, seen by the next key, also drops the old composition")
    func fieldSwitchSeenByNextKey() {
        let (harness, field) = start()
        defer { harness.finish() }
        field.client.insertText("메모 ", replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.type("gks")
        harness.churnFocus(of: field, during: .insertText, nestedActivation: false)
        harness.type("r")
        field.client.ignoresEdits = false
        field.client.showOtherField("검색")
        harness.type("k")
        #expect(field.client.text == "검색ㅏ", "not 검색가 from the ㄱ typed in 메모")
    }

    @Test("A real focus change nested in the commit finishes the key, then commits into the old field")
    func nestedFocusChange() {
        let (harness, first) = start()
        defer { harness.finish() }
        let second = harness.makeField(bundleID: "com.pritype.imk-harness.other")
        harness.type("gks")
        harness.moveFocus(from: first, to: second, during: .insertText)
        harness.type("r")
        #expect(first.client.text == "한ㄱ")
        #expect(first.client.markedText == nil)
        #expect(second.client.text.isEmpty)
        harness.type("rk")
        #expect(second.client.markedText == "가")
        #expect(first.client.text == "한ㄱ")
    }

    @Test("A syllable the host committed itself during the churn is not typed twice")
    func hostCommittedDuringChurn() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("g")
        harness.churnFocus(of: field, during: .setMarkedText, nestedActivation: false)
        harness.type("k")
        field.client.ignoresEdits = false
        field.client.unmarkText()
        harness.completeActivation(field)
        #expect(field.client.text == "하")
        #expect(field.client.markedText == nil)
        harness.type("s")
        #expect(field.client.text == "하ㄴ", "not 하하ㄴ")
    }

    @Test("A syllable the host dropped is marked again, even after the same syllable")
    func hostDroppedSameSyllable() {
        let (harness, field) = start()
        defer { harness.finish() }
        harness.type("rkr")
        harness.churnFocus(of: field, during: .setMarkedText, nestedActivation: false)
        harness.type("k")                  // commits 가, marks the second 가
        field.client.ignoresEdits = false
        field.client.discardMarkedText()
        #expect(field.client.text == "가")
        harness.completeActivation(field)
        #expect(field.client.text == "가가")
        #expect(field.client.markedText == "가")
    }

    @Test("Text already before the caret is not mistaken for a syllable the host committed")
    func existingTextIsNotTheSyllable() {
        let (harness, field) = start()
        defer { harness.finish() }
        field.client.insertText("가", replacementRange: NSRange(location: NSNotFound, length: 0))
        harness.type("r")
        harness.churnFocus(of: field, during: .setMarkedText, nestedActivation: false)
        harness.type("k")                  // marks 가 after the 가 already there
        field.client.ignoresEdits = false
        field.client.discardMarkedText()
        harness.completeActivation(field)
        #expect(field.client.text == "가가")
        #expect(field.client.markedText == "가")
    }

    @Test("A churn inside the first key's context analysis keeps one session (direct insertion)")
    func churnInsideAnalysisDirectInsertion() {
        let (harness, field) = start(bundleID: "com.nousresearch.hermes")
        defer { harness.finish() }
        // The analysis asks for the attributes only under a Secure Input warning.
        field.client.reportsGlobalSecureInput = true
        harness.churnFocus(of: field, during: .validAttributes)
        harness.type("gks")
        #expect(field.client.attributeQueries > 0, "the churn ran inside the analysis")
        #expect(field.client.text == "한", "not ㅎ한 from a second session's adapter")
        harness.type("rmf")
        #expect(field.client.text == "한글")
    }

    @Test("A churn inside the first key's context analysis composes normally (marked text)")
    func churnInsideAnalysisMarkedText() {
        let (harness, field) = start()
        defer { harness.finish() }
        field.client.reportsGlobalSecureInput = true
        harness.churnFocus(of: field, during: .validAttributes)
        harness.type("gksrmf")
        #expect(field.client.attributeQueries > 0, "the churn ran inside the analysis")
        #expect(field.client.text == "한글")
        #expect(field.client.markedText == "글")
    }
}
