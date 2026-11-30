import Cocoa
import Testing
@testable import PriTypeCore
import PriTypeIMKHarness

/// Every order in which IMK tells the input method of an app switch, with
/// every spacing between the calls, played one by one.
///
/// A person leaves a field and types a syllable into another one, of another
/// app or of another window of the same app. What IMK does around that was
/// recorded on 2026-11-30 from 56 switches among five apps (ARCHITECTURE.md,
/// "조합 종료 단일 경로"):
///
/// - It deactivates the old controller and activates the new one, in either
///   order; a click activates the new one only with its first key.
/// - A key typed within about 13 ms of the switch goes to a first controller
///   of the new app, activated first or not, which IMK replaces 4 to 26 ms
///   after it took over.
/// - KakaoTalk, when it is the app left, is activated again, asked to commit
///   and deactivated again within a millisecond of its deactivation, before
///   the new field's activation or after it.
///
/// `InputSequenceTests` plays some of these by chance, in one order each and
/// with no time between the calls, and its oracle cannot see a syllable that
/// was split. This lists every interleaving of them.
///
/// Whatever the order: the syllable typed in the old field stays there, the
/// new field gets its syllable whole, and a second commit changes nothing.
///
/// The first test plays more than was recorded: every position of the two
/// calls among the keys, with time before any of them. The others list only
/// what was recorded, because the churn rules are bets on what IMK does, and
/// outside it they lose: a pass back through a live field of the
/// same app leaves the syllable in it; a first controller not left within
/// `churnWindow` of taking over commits its jamo where no field shows it; and
/// a syllable carried by a pass back is committed, ending it, when the next
/// key takes longer than the wait for it (0.3 s).
@Suite("IMK lifecycle orders around an app switch", .serialized)
@MainActor
struct LifecycleOrderTests {
    enum Event: Hashable, CustomStringConvertible, Sendable {
        case deactivateOld
        /// IMK passing back through the app just left: it is activated again,
        /// asked to commit, and deactivated again.
        case activateOld, commitOld
        case activateNew
        /// A key into the new field's controller.
        case key(Int)
        /// The first key, handed to a controller IMK is about to retire.
        case keyToRetired
        case activateRetired, deactivateRetired

        var description: String {
            switch self {
            case .deactivateOld: return "deactivate old"
            case .activateOld: return "activate old"
            case .commitOld: return "commit old"
            case .activateNew: return "activate new"
            case .key(let index): return "key \(index)"
            case .keyToRetired: return "key 0 to retired"
            case .activateRetired: return "activate retired"
            case .deactivateRetired: return "deactivate retired"
            }
        }

        var isKeyIntoNewField: Bool {
            if case .key = self { return true }
            return false
        }
    }

    /// How long after the event before it an event comes, beyond the 20 ms
    /// between two keys of a fast typist.
    enum Pause: CaseIterable, CustomStringConvertible, Sendable {
        /// At once.
        case none
        /// Later than IMK's churn lasts (`PriTypeInputController.churnWindow`).
        case pastChurn
        /// After every wait for a reactivation has run out.
        case long

        var description: String {
            switch self {
            case .none: return ""
            case .pastChurn: return "60ms, "
            case .long: return "300ms and timers, "
            }
        }
    }

    struct Variant: CustomStringConvertible, Sendable {
        var directInsertion: Bool
        /// Whether the field left behind still shows a syllable being typed.
        var oldIsComposing: Bool
        /// Whether both fields belong to one app: two windows of TextEdit,
        /// each with its own controller and client.
        var sameApp: Bool

        var description: String {
            "\(directInsertion ? "direct" : "marked"), old field \(oldIsComposing ? "composing" : "idle"), "
                + (sameApp ? "same app" : "two apps")
        }

        static let all: [Variant] = [false, true].flatMap { direct in
            [false, true].flatMap { composing in
                [false, true].map { Variant(directInsertion: direct, oldIsComposing: composing, sameApp: $0) }
            }
        }
    }

    /// The keys of 한, typed into the new field.
    private static let keys = Array("gks")

    /// Every interleaving of `tracks`, each track keeping its own order.
    static func interleavings(of tracks: [[Event]]) -> [[Event]] {
        let live = tracks.filter { !$0.isEmpty }
        guard !live.isEmpty else { return [[]] }
        return live.indices.flatMap { index -> [[Event]] in
            var rest = live
            rest[index].removeFirst()
            return interleavings(of: rest).map { [live[index][0]] + $0 }
        }
    }

    /// Every spacing of `order`, each event taking one of the pauses
    /// `pauses(index)` allows.
    static func spacings(of order: [Event], pauses: (Int) -> [Pause]) -> [[Pause]] {
        order.indices.reduce([[]]) { spacings, index in
            spacings.flatMap { spacing in pauses(index).map { spacing + [$0] } }
        }
    }

    // MARK: Both controllers live

    /// With no wait scheduled in any of these orders, a pause longer than the
    /// churn adds nothing, so there are two per event.
    @Test("Each field keeps its own syllable, whole", arguments: Variant.all)
    func appSwitch(variant: Variant) {
        let orders = Self.interleavings(of: [[.deactivateOld], [.activateNew], Self.keys.indices.map(Event.key)])
        var tally = Tally()
        for order in orders {
            // The first event follows the person's click, which takes its time.
            for spacing in Self.spacings(of: order, pauses: { $0 > 0 ? [.none, .pastChurn] : [.none] }) {
                tally.add(play(order, spacing: spacing, variant: variant))
            }
        }
        #expect(orders.count == 20 && tally.runs == 20 * 16)
        // Real text is written where the field was activated before its first
        // key by more than the churn lasts; anywhere else the syllable is marked.
        #expect(tally.wroteRealText == (variant.directInsertion ? 44 : 0))
        report(tally, variant)
    }

    /// The old app's deactivation arrives while the new field's first key is
    /// inside a call into its host (recorded once, TextEdit to KakaoTalk).
    @Test("The old field's deactivation nested in the new field's first key ends neither syllable",
          arguments: Variant.all)
    func oldDeactivationInsideTheFirstKey(variant: Variant) {
        let orders = Self.interleavings(of: [[.activateNew], Self.keys.indices.map(Event.key)])
        var tally = Tally()
        for order in orders {
            for spacing in Self.spacings(of: order, pauses: { $0 > 0 ? [.none, .pastChurn] : [.none] }) {
                tally.add(play(order, spacing: spacing, variant: variant, deactivatesOldInsideKey: 0))
            }
        }
        #expect(orders.count == 4 && tally.runs == 4 * 8)
        report(tally, variant)
    }

    // MARK: The first key goes to a controller IMK retires

    @Test("A syllable begun in a controller IMK retires continues in the field",
          arguments: Variant.all, [false, true])
    func firstKeyToARetiredController(variant: Variant, activatesIt: Bool) {
        let retired: [Event] = activatesIt ? [.activateRetired, .keyToRetired, .deactivateRetired] : [.keyToRetired]
        let orders = Self.interleavings(of: [[.deactivateOld], retired, [.activateNew], [.key(1), .key(2)]])
            .filter(Self.isKnownOrder)
        var tally = Tally()
        for order in orders {
            for spacing in Self.knownSpacings(of: order) {
                tally.add(play(order, spacing: spacing, variant: variant))
            }
        }
        #expect(orders.count == (activatesIt ? 84 : 15) && tally.runs == (activatesIt ? 427 : 70))
        report(tally, variant)
    }

    // MARK: IMK passes back through the app just left

    /// That app merely passing by must not end the new field's syllable,
    /// whether it was begun in the field or in a controller IMK retired.
    @Test("A pass back through the app just left does not end the new field's syllable",
          arguments: Variant.all.filter { !$0.sameApp }, [nil, false, true] as [Bool?])
    func passBackThroughTheAppLeft(variant: Variant, retiredIsActivated: Bool?) {
        let passBack: [Event] = [.deactivateOld, .activateOld, .commitOld, .deactivateOld]
        let keys: [[Event]]
        switch retiredIsActivated {
        case nil: keys = [Self.keys.indices.map(Event.key)]
        case false?: keys = [[.keyToRetired], [.key(1), .key(2)]]
        case true?: keys = [[.activateRetired, .keyToRetired, .deactivateRetired], [.key(1), .key(2)]]
        }
        let orders = Self.interleavings(of: [passBack, [.activateNew]] + keys).filter(Self.isKnownOrder)
        var tally = Tally()
        for order in orders {
            for spacing in Self.knownSpacings(of: order) {
                tally.add(play(order, spacing: spacing, variant: variant))
            }
        }
        switch retiredIsActivated {
        case nil: #expect(orders.count == 24 && tally.runs == 318)
        case false?: #expect(orders.count == 16 && tally.runs == 94)
        case true?: #expect(orders.count == 200 && tally.runs == 1167)
        }
        report(tally, variant)
    }

    /// The orders that were recorded: a key that goes astray is followed by
    /// the field's activation and by the field's own keys, and a pass back
    /// through the app left, three calls in one millisecond, is over before a
    /// second key is typed.
    private static func isKnownOrder(_ order: [Event]) -> Bool {
        let firstKey = order.firstIndex(of: .keyToRetired) ?? order.firstIndex(of: .key(0)) ?? 0
        let secondKey = order.firstIndex(of: .key(1)) ?? order.count
        if let astray = order.firstIndex(of: .keyToRetired) {
            guard let field = order.firstIndex(of: .activateNew), astray < field, astray < secondKey else { return false }
        }
        if let passBack = order.firstIndex(of: .activateOld) {
            guard let over = order.lastIndex(of: .deactivateOld), over < secondKey,
                  !(passBack...over).contains(firstKey) else { return false }
        }
        return true
    }

    /// The spacings a person and IMK produce in such an order. IMK's calls
    /// come bunched at the switch, and a key typed before one of them came
    /// with the bunch; the keys after them come when the person types them.
    /// Three things bound those:
    /// - the first controller is left within the churn of taking over;
    /// - the field is activated before the wait for it has run out;
    /// - a syllable a pass back carried away is taken up again by the field's
    ///   activation or, when a key comes first, by that key, which comes
    ///   before the same wait has run out.
    private static func knownSpacings(of order: [Event]) -> [[Pause]] {
        let astray = order.firstIndex(of: .keyToRetired)
        let leavers: [Event] = [.deactivateRetired, .activateOld, .activateNew, .key(1)]
        let left = astray.flatMap { astray in order.indices.first { $0 > astray && leavers.contains(order[$0]) } } ?? -1
        let passBack = order.firstIndex(of: .activateOld)
        let bunch = max(left, passBack.flatMap { _ in order.lastIndex(of: .deactivateOld) } ?? -1)
        let field = order.firstIndex(of: .activateNew) ?? 0
        let carriedAway = passBack.map { passBack in
            order[..<passBack].contains { $0.isKeyIntoNewField || $0 == .keyToRetired }
        } ?? false
        let taker = order.indices.first { $0 > bunch && (order[$0].isKeyIntoNewField || order[$0] == .activateNew) }
        return spacings(of: order) { index in
            guard order[index].isKeyIntoNewField, index > bunch else { return [.none] }
            if (astray != nil && index < field) || (carriedAway && index == taker) { return [.none, .pastChurn] }
            return Pause.allCases
        }
    }

    // MARK: Playing an order

    private struct Tally {
        var runs = 0
        var failures: [String] = []
        /// Runs in which the new field's syllable was written as real text.
        var wroteRealText = 0

        mutating func add(_ run: (failure: String?, wroteRealText: Bool)) {
            runs += 1
            run.failure.map { failures.append($0) }
            if run.wroteRealText { wroteRealText += 1 }
        }
    }

    private func report(_ tally: Tally, _ variant: Variant) {
        for failure in tally.failures.prefix(8) { Issue.record("\(failure)") }
        #expect(tally.failures.isEmpty, "\(tally.failures.count) of \(tally.runs) orders failed (\(variant))")
    }

    /// Plays one order. Returns what went wrong, if anything.
    private func play(_ order: [Event], spacing: [Pause], variant: Variant,
                      deactivatesOldInsideKey nested: Int? = nil) -> (failure: String?, wroteRealText: Bool) {
        let config = ConfigurationManager.shared
        let savedPolicy = config.experimentalDirectInsertion
        config.experimentalDirectInsertion = variant.directInsertion
        defer { config.experimentalDirectInsertion = savedPolicy }

        PriTypeInputController.resetSystemModeTracking()
        let harness = IMKHarness()
        defer { harness.finish() }
        let newApp = variant.sameApp ? "com.pritype.order.old" : "com.pritype.order.new"
        let old = harness.makeField(bundleID: "com.pritype.order.old")
        let new = harness.makeField(bundleID: newApp)
        // A client IMK is about to take away shows nothing it is sent.
        let retired = harness.makeField(bundleID: newApp)
        retired.client.ignoresEdits = true
        // The harness's hosts keep a document and read it back.
        [old, new].forEach { DirectInsertionAdapter.noteReadsBack($0.client.bundleID) }

        var problems: [String] = []
        harness.focus(old)
        harness.type("rk")
        if variant.directInsertion, !isRealText(in: old) { problems.append("the old field's syllable is not real text") }
        if !variant.oldIsComposing { harness.click() }
        // A person takes longer to move to another field than IMK's churn lasts.
        harness.wait(IMKHarness.clickTime)

        var trail = ""
        var wroteRealText = false
        func press(_ key: Character, into field: IMKHarness.Field) {
            let keyDown = harness.makeEvent(typing: key)
            field.client.keyDownWillReachInputMethod()
            let handled = field.controller.handle(keyDown, client: field.client)
            field.client.finishKeyDown(keyDown, handledByInputMethod: handled)
        }
        for (event, pause) in zip(order, spacing) {
            switch pause {
            case .none: break
            case .pastChurn: harness.wait(0.06)
            case .long:
                harness.wait(0.3)
                harness.runDeferredDeactivations()
            }
            trail += "\(pause)\(event) → "
            switch event {
            case .deactivateOld: old.controller.deactivateServer(old.client)
            case .activateOld: old.controller.activateServer(old.client)
            case .commitOld: old.controller.commitComposition(old.client)
            case .activateNew: harness.activateAhead(new)
            case .activateRetired: retired.controller.activateServer(retired.client)
            case .deactivateRetired: retired.controller.deactivateServer(retired.client)
            case .keyToRetired: press(Self.keys[0], into: retired)
            case .key(let index):
                var nestedIsDelivered = index != nested
                if index == nested {
                    // Inside the first call the key makes into its host.
                    new.client.onEveryCall = { _ in
                        guard !nestedIsDelivered else { return }
                        nestedIsDelivered = true
                        old.controller.deactivateServer(old.client)
                    }
                }
                press(Self.keys[index], into: new)
                new.client.onEveryCall = nil
                if !nestedIsDelivered { problems.append("key \(index) made no call to nest the deactivation in") }
            }
            // Engine, adapter and host agree on the new field's syllable while
            // its controller owns the engine: after its keys, and after an
            // activation that took a carried syllable over.
            if event.isKeyIntoNewField || event == .activateNew, let disagreement = LiveSyllable.disagreement(in: new) {
                problems.append("after \(event): \(disagreement)")
            }
            wroteRealText = wroteRealText || isRealText(in: new)
            if old.client.text != "가" { problems.append("old field holds '\(old.client.text)' after \(event)") }
        }

        // End what is still under way, as `InputSequenceTests` does.
        new.controller.commitComposition(new.client)
        harness.wait(0.3)
        harness.runDeferredDeactivations()
        PriTypeInputController.commitCarriedComposition()
        let (oldText, newText) = (old.client.text, new.client.text)
        if oldText != "가" { problems.append("old field ends as '\(oldText)'") }
        if newText != "한" { problems.append("new field ends as '\(newText)'") }
        if old.client.markedText != nil || new.client.markedText != nil {
            problems.append("a syllable is still marked: '\(old.client.markedText ?? "")', '\(new.client.markedText ?? "")'")
        }
        // The retired client is sent its jamo once, to show it, and nothing after.
        let sentToRetired = retired.client.calls.filter { if case .host = $0 { return false } else { return true } }
        if sentToRetired != (order.contains(.keyToRetired) ? [.dropped("ㅎ")] : []) {
            problems.append("the retired client was sent \(sentToRetired)")
        }
        new.controller.commitComposition(new.client)
        old.controller.commitComposition(old.client)
        if old.client.text != oldText || new.client.text != newText {
            problems.append("a second commit left '\(old.client.text)' and '\(new.client.text)'")
        }
        return (problems.isEmpty ? nil : "\(problems.joined(separator: "; ")) at: \(trail)settle", wroteRealText)
    }

    private func isRealText(in field: IMKHarness.Field) -> Bool {
        if let direct = field.controller.currentAdapter as? DirectInsertionAdapter, case .directLive = direct.state {
            return true
        }
        return false
    }
}
