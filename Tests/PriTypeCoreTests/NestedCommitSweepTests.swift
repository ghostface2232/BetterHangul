import Cocoa
import Testing
@testable import PriTypeCore
import PriTypeIMKHarness

/// A click commit delivered inside every call into the host that a short key
/// sequence makes, one call at a time.
///
/// `InputSequenceTests` plays a click between two keys. A host can also ask for
/// the commit while the input method is inside a call into it, and where that
/// call falls decides what is already written: 한 + ㄱ typed ㄱ twice when the
/// commit came inside the insert of 한 (2.10.2), and direct insertion lost the
/// same ㄱ. Those two have tests of their own (`ReentrantLifecycleTests`). This
/// one does not know which call matters: it tries them all, for each delivery.
@Suite("Click commits nested in host calls", .serialized)
@MainActor
struct NestedCommitSweepTests {
    enum Delivery: String, CaseIterable, Sendable {
        /// Marked text, the default.
        case marked
        /// Real text rewritten in place, in a host that reads its text back.
        case direct
        /// Real text in an app that has not read any text back yet: its first
        /// syllable is marked, and each later one asks for the text before it.
        case directUnproven
        /// Real text in Hermes, which also hands the page keys the input method
        /// handled (`ClientCompatibilityPolicy.usesChromiumKeyHandling`).
        case hermes

        var writesRealText: Bool { self == .direct || self == .directUnproven }
    }

    /// Apps that read back are remembered for the life of the process, so an
    /// unproven one needs a bundle ID no run has used.
    private static var unprovenApps = 0

    private static func bundleID(for delivery: Delivery) -> String {
        switch delivery {
        case .marked, .direct: return "com.pritype.sweep"
        case .hermes: return "com.nousresearch.hermes"
        case .directUnproven:
            unprovenApps += 1
            return "com.pritype.sweep.unproven\(unprovenApps)"
        }
    }

    /// Syllable boundaries with and without a final moving on (한글, 가가), a
    /// word boundary, a character that is not a jamo, a lone vowel and a double
    /// final that splits (닭 + ㅏ).
    nonisolated static let sequences = ["gksrmf", "rkrk", "dks sud", "rk1sk", "krk", "ekfrk"]

    @Test("Every keystroke lands once wherever the commit falls",
          arguments: Delivery.allCases, sequences)
    func commitInsideEachHostCall(delivery: Delivery, keys: String) {
        let undisturbed = play(keys, delivery: delivery, commitInsideCall: nil)
        #expect(undisturbed.text == Self.compose(keys), "undisturbed, \(delivery) \(keys)")

        for call in 0..<undisturbed.calls {
            let run = play(keys, delivery: delivery, commitInsideCall: call)
            guard let commit = run.commit else {
                Issue.record("call \(call) was never reached, \(delivery) \(keys)")
                continue
            }
            let at = "\(delivery) \(keys): commit inside call \(call) (\(commit.call)) of key \(commit.key)"
            // The commit ends the syllable as it stands when it arrives: with
            // the key being handled in it, or before that key composed.
            let expected = Set([commit.key, commit.key + 1].map { split in
                Self.compose(String(keys.prefix(split))) + Self.compose(String(keys.dropFirst(split)))
            })
            #expect(expected.contains(run.text), "typed '\(run.text)', expected one of \(expected.sorted()) at \(at)")
            #expect(run.disagreements.isEmpty, "\(run.disagreements) at \(at)")
            #expect(run.textAfterSecondCommit == run.text, "a second commit changed the text at \(at)")
        }
    }

    /// The same for a candidate being chosen: the commit arrives inside a call
    /// the choice makes. The word is replaced once, or left as typed.
    @Test("A candidate lands once, or not at all, wherever the commit falls",
          arguments: Delivery.allCases, ["한국", "한", "한국 수"])
    func commitInsideEachCallOfAChoice(delivery: Delivery, typed: String) throws {
        let undisturbed = choose(after: typed, delivery: delivery, commitInsideCall: nil)
        let entry = try #require(undisturbed.entry, "\(delivery) \(typed): no candidates")
        let stem = String(typed.dropLast(entry.hangul.count))
        #expect(undisturbed.text == stem + entry.hanja, "undisturbed, \(delivery) \(typed)")

        for call in 0..<undisturbed.calls {
            let run = choose(after: typed, delivery: delivery, commitInsideCall: call)
            let at = "\(delivery) \(typed): commit inside call \(call) of the choice"
            #expect([typed, stem + entry.hanja].contains(run.text), "typed '\(run.text)' at \(at)")
            #expect(run.textAfterSecondCommit == run.text, "a second commit changed the text at \(at)")
        }
    }

    private struct Choice {
        var entry: HanjaEntry?
        var text = ""
        var textAfterSecondCommit = ""
        var calls = 0
    }

    private func choose(after typed: String, delivery: Delivery, commitInsideCall target: Int?) -> Choice {
        let config = ConfigurationManager.shared
        let savedPolicy = config.experimentalDirectInsertion
        config.experimentalDirectInsertion = delivery.writesRealText
        defer { config.experimentalDirectInsertion = savedPolicy }

        PriTypeInputController.resetSystemModeTracking()
        let harness = IMKHarness()
        defer { harness.finish() }
        let bundleID = Self.bundleID(for: delivery)
        let field = harness.makeField(bundleID: bundleID)
        field.client.usesChromiumKeyHandling = delivery == .hermes
        if delivery != .directUnproven { DirectInsertionAdapter.noteReadsBack(bundleID) }
        harness.focus(field)

        var choice = Choice()
        harness.type(Dubeolsik.keys(for: typed))
        harness.pressHanjaKey()
        guard let entry = harness.candidates.entries.first else { return choice }
        choice.entry = entry

        field.client.onEveryCall = { _ in
            let index = choice.calls
            choice.calls += 1
            if index == target { harness.click() }
        }
        harness.candidates.choose(1)
        field.client.onEveryCall = nil

        harness.click()
        choice.text = field.client.text
        harness.click()
        choice.textAfterSecondCommit = field.client.text
        return choice
    }

    // MARK: A run

    private struct Outcome {
        /// The document once the last syllable is committed.
        var text = ""
        var textAfterSecondCommit = ""
        /// Calls into the host the keys made.
        var calls = 0
        /// Where the commit was delivered: which kind of call, in which key.
        var commit: (call: FakeTextClient.Reentry, key: Int)?
        /// Keys after which engine, adapter and host did not agree on the syllable.
        var disagreements: [String] = []
    }

    private func play(_ keys: String, delivery: Delivery, commitInsideCall target: Int?) -> Outcome {
        let config = ConfigurationManager.shared
        let savedPolicy = config.experimentalDirectInsertion
        config.experimentalDirectInsertion = delivery.writesRealText
        defer { config.experimentalDirectInsertion = savedPolicy }

        PriTypeInputController.resetSystemModeTracking()
        let harness = IMKHarness()
        defer { harness.finish() }
        let bundleID = Self.bundleID(for: delivery)
        let field = harness.makeField(bundleID: bundleID)
        field.client.usesChromiumKeyHandling = delivery == .hermes
        if delivery != .directUnproven { DirectInsertionAdapter.noteReadsBack(bundleID) }
        harness.focus(field)

        var outcome = Outcome()
        var key = 0
        field.client.onEveryCall = { call in
            let index = outcome.calls
            outcome.calls += 1
            guard index == target else { return }
            outcome.commit = (call, key)
            harness.click()
        }
        for (index, character) in keys.enumerated() {
            key = index
            harness.type(String(character))
            if let disagreement = LiveSyllable.disagreement(in: field) {
                outcome.disagreements.append("after key \(index): \(disagreement)")
            }
        }
        field.client.onEveryCall = nil

        harness.click()
        outcome.text = field.client.text
        if field.client.markedText != nil || PriTypeInputController.sharedComposer.hasActiveComposition {
            outcome.disagreements.append("a syllable is still being composed after the last commit")
        }
        harness.click()
        outcome.textAfterSecondCommit = field.client.text
        return outcome
    }

    /// What `keys` type with nothing in the way, by the engine alone.
    static func compose(_ keys: String) -> String {
        var engine = DubeolsikEngine()
        var text = String.UnicodeScalarView()
        for key in keys {
            if let step = engine.type(key) {
                step.committed.map { text.append($0) }
            } else {
                engine.flush().map { text.append($0) }
                text.append(contentsOf: key.unicodeScalars)
            }
        }
        engine.flush().map { text.append($0) }
        return String(text)
    }
}

// MARK: - The live syllable

/// Whether the engine, the delivery adapter and the host agree on the syllable
/// being typed. Reads the fake host's document itself, never through the
/// queries the input method makes, so a check changes nothing it checks.
@MainActor
enum LiveSyllable {
    /// What disagrees in `field`, or `nil` when nothing does.
    ///
    /// - Parameter hostAnswersTruly: `false` for a host whose reports trail its
    ///   document or which drops replacement ranges. Real text lands where such
    ///   a host puts it, not where the adapter was told, and the adapter learns
    ///   of it from the next key's check (`DirectInsertionAdapter.prepareForInput`).
    static func disagreement(in field: IMKHarness.Field, hostAnswersTruly: Bool = true) -> String? {
        let engine = PriTypeInputController.sharedComposer.preeditForDisplay
        let marked = field.client.markedText ?? ""
        let adapter = field.controller.currentAdapter

        if adapter is ImmediateModeAdapter {
            // Finder's desktop is shown nothing until the syllable is done.
            return marked.isEmpty ? nil : "immediate mode marked '\(marked)'"
        }
        guard let direct = adapter as? DirectInsertionAdapter else {
            return marked == engine ? nil : "engine holds '\(engine)', the host marks '\(marked)'"
        }
        switch direct.state {
        case .markedFallback:
            return marked == engine ? nil : "engine holds '\(engine)', the host marks '\(marked)' (fallback)"
        case .idle:
            return engine.isEmpty && marked.isEmpty
                ? nil : "nothing is live, yet engine holds '\(engine)' and the host marks '\(marked)'"
        case let .directLive(range, text):
            let written = hostAnswersTruly ? field.client.string(from: range, actualRange: nil) ?? "" : text
            return marked.isEmpty && text == engine && written == text
                ? nil : "engine holds '\(engine)', the adapter '\(text)', the document '\(written)', marked '\(marked)'"
        }
    }
}
