import Testing
@testable import PriTypeCore
import PriTypeIMKHarness

/// The 두벌식 automaton on its own: keys in, text out, no host.
@Suite("DubeolsikEngine")
struct DubeolsikEngineTests {
    /// What typing `keys` leaves behind: everything committed, then the syllable
    /// still being typed. "<" is Backspace.
    private func type(_ keys: String) -> (committed: String, composing: String) {
        var engine = DubeolsikEngine()
        var committed = ""
        for key in keys {
            if key == "<" {
                engine.backspace()
                continue
            }
            guard let step = engine.type(key) else {
                Issue.record("\(key) is not a letter key")
                continue
            }
            committed += step.committed.map(String.init) ?? ""
            #expect(step.composing == engine.composing)
        }
        return (committed, engine.composing.map(String.init) ?? "")
    }

    private func text(_ keys: String) -> String {
        let result = type(keys)
        return result.committed + result.composing
    }

    @Test("Syllables, compound vowels and compound finals of the standard layout")
    func standardSyllables() {
        #expect(text("gksrmf") == "한글")
        #expect(text("dkssudgktpdy") == "안녕하세요")
        #expect(text("rhkd") == "광")                  // ㅘ
        #expect(text("dnjs") == "원")                  // ㅝ
        #expect(text("dml") == "의")                   // ㅢ
        #expect(text("ekfr") == "닭")                  // ㄺ
        #expect(text("rkqt") == "값")                  // ㅄ
        #expect(text("rhkfr") == "괅")                 // five keys in one syllable
    }

    @Test("Every compound vowel, and every compound final with where it splits")
    func everyCompound() {
        #expect(text("rhkrhorhlrnjrnprnlrml") == "과괘괴궈궤귀긔")
        let finals: [(keys: String, final: UInt32, split: String)] = [
            ("rt", 3, "각사"), ("sw", 5, "간자"), ("sg", 6, "간하"), ("fr", 9, "갈가"),
            ("fa", 10, "갈마"), ("fq", 11, "갈바"), ("ft", 12, "갈사"), ("fx", 13, "갈타"),
            ("fv", 14, "갈파"), ("fg", 15, "갈하"), ("qt", 18, "갑사")
        ]
        for (keys, final, split) in finals {
            #expect(text("rk" + keys) == String(Unicode.Scalar(0xAC00 + final)!), "가 + \(keys)")
            #expect(text("rk" + keys + "k") == split)
        }
    }

    @Test("A final moves on to the vowel after it, a compound final by its second half")
    func finalsMoveOn() {
        #expect(text("ekfrk") == "달가")
        #expect(text("rkqtdl") == "값이")
        #expect(text("dlfrdj") == "읽어")
        #expect(text("qkRk") == "바까", "ㄲ typed with Shift moves whole")
        #expect(text("dlTj") == "이써", "and so does ㅆ")
        #expect(text("ekfrj") == "달거", "into any vowel")
        #expect(text("rkqtj") == "갑서")
        #expect(text("rhkdh") == "과오", "ㅇ after a compound vowel")
    }

    @Test("Combinations the standard layout does not have stay apart")
    func nonStandardCombinationsStayApart() {
        #expect(text("dkl") == "아ㅣ", "ㅏ + ㅣ is not ㅐ")
        #expect(text("rkrr") == "각ㄱ", "no doubled final ㄱ")
        #expect(text("rktt") == "갓ㅅ", "no doubled final ㅅ")
        #expect(text("rr") == "ㄱㄱ", "no doubled initial")
        #expect(text("rkE") == "가ㄸ", "ㄸ cannot end a syllable")
        #expect(text("ks") == "ㅏㄴ", "a consonant after a lone vowel starts anew (no 모아치기)")
        #expect(text("hk") == "ㅘ", "a lone compound vowel still composes")
    }

    @Test("Shift picks the doubled consonants and ㅒ ㅖ; other letters type as unshifted")
    func shiftedLetters() {
        #expect(text("RkEkQkTkWk") == "까따빠싸짜")
        #expect(text("dOdP") == "얘예")
        #expect(text("DKSSUD") == "안녕", "Shift on the other letters changes nothing")
    }

    @Test("Backspace undoes one keystroke, not one jamo")
    func backspaceUndoesAKeystroke() {
        #expect(type("ekfr<").composing == "달", "닭 → 달")
        #expect(text("ekfr<k") == "다라", "and the ㄹ it leaves moves on like any final")
        #expect(type("do<").composing == "ㅇ", "ㅐ typed with one key goes whole")
        #expect(type("dhk<").composing == "오", "ㅘ typed as ㅗ + ㅏ steps back to ㅗ")
        #expect(type("qkR<").composing == "바", "ㄲ typed with Shift goes whole")
        #expect(type("r<").composing.isEmpty)
        #expect(type("<").composing.isEmpty, "nothing to undo")
        // The syllable a final moved into was typed as two keys.
        let split = type("ekfrk<")
        #expect(split.committed == "달")
        #expect(split.composing == "ㄱ")
        // Its second key goes too, and the syllable before stays committed.
        let splitTwice = type("ekfrk<<")
        #expect(splitTwice.committed == "달")
        #expect(splitTwice.composing.isEmpty)
        #expect(text("ekfrk<r") == "달ㄱㄱ", "the ㄱ left over takes no consonant")
        let single = type("rksk<")
        #expect(single.committed == "가", "a single final that moved on")
        #expect(single.composing == "ㄴ")
        #expect(type("hk<").composing == "ㅗ", "a lone compound vowel steps back")
        #expect(text("hkr") == "ㅘㄱ", "and takes no consonant")
        #expect(type("rhkfr<<<<<").composing.isEmpty, "all five keys of 괅")
    }

    @Test("Flush ends the syllable and returns it")
    func flush() {
        var engine = DubeolsikEngine()
        _ = engine.type("g")
        _ = engine.type("k")
        #expect(engine.flush() == "하")
        #expect(!engine.isComposing)
        #expect(engine.flush() == nil)
    }

    @Test("Keys that are not letters are left alone")
    func nonLetters() {
        var engine = DubeolsikEngine()
        for key: Character in ["1", " ", ";", "é", "ㄱ", "😀"] {
            #expect(engine.type(key) == nil)
        }
        #expect(!engine.isComposing)
        // Nor do they touch a syllable being typed.
        _ = engine.type("g")
        _ = engine.type("k")
        #expect(engine.type("1") == nil)
        #expect(engine.composing == "하")
        engine.backspace()
        #expect(engine.composing == "ㅎ")
    }

    /// The automaton holds one syllable at a time, so what a text's keys make of
    /// it depends only on each syllable and on the boundary into the next — where
    /// a final either stays or moves on, which the next syllable's first vowel
    /// decides. Every syllable, alone and before every initial, is all of it.
    @Test("Typing the keys of any text gives the text back: every syllable, every boundary")
    func everyTextRoundTrips() {
        let syllables = (0xAC00...0xD7A3).map { String(Unicode.Scalar($0)!) }
        // 가 까 나 … 하: each initial, with the vowel that decides the boundary.
        let followers = [""] + (0..<19).map { String(Unicode.Scalar(0xAC00 + $0 * 21 * 28)!) }
        var different: [String] = []
        for syllable in syllables {
            for follower in followers {
                let written = syllable + follower
                if text(Dubeolsik.keys(for: written)) != written { different.append(written) }
            }
        }
        #expect(different.isEmpty, "\(different.count) texts came back otherwise: \(different.prefix(10))")
    }

    /// The property the pipeline's own sequence test builds on
    /// (`InputSequenceTests`): whatever order the keys come in, each one ends up
    /// in the text once, where it was typed. Reading the text back into keys
    /// gives exactly the keys that were typed, less the ones Backspace undid —
    /// the combinations the standard layout lacks (ㅏ + ㅣ, ㄱ + ㄱ) and 모아치기
    /// would each read back as other keys.
    @Test("Random keys: each lands in the text once, as an NFC scalar, and Backspace undoes one",
          arguments: 0..<50)
    func keystrokesAreConserved(seed: Int) throws {
        var state = UInt64(seed + 1) &* 0x9E3779B97F4A7C15
        func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
        // "<" is Backspace, as often as a letter of the layout.
        let keys = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ<<<<<<<<")
        var engine = DubeolsikEngine()
        var committed = ""
        // The keys still standing: those typed, less those Backspace undid, as
        // the layout reads them (Shift on a letter without a shifted jamo is none).
        var standing = ""
        for _ in 0..<300 {
            let key = keys[next(keys.count)]
            if key == "<" {
                if engine.backspace() { standing.removeLast() }
            } else {
                let before = engine
                guard let step = engine.type(key) else {
                    Issue.record("\(key) is a letter")
                    return
                }
                for scalar in [step.committed, step.composing].compactMap({ $0 }) {
                    let text = String(scalar)
                    #expect(text == text.precomposedStringWithCanonicalMapping)
                    #expect((0xAC00...0xD7A3).contains(scalar.value) || (0x3131...0x3163).contains(scalar.value))
                }
                #expect(step.composing != nil, "a letter always leaves something composing")
                // Undoing a key that did not commit anything puts the syllable back.
                if step.committed == nil {
                    var undone = engine
                    undone.backspace()
                    #expect(undone.composing == before.composing)
                }
                committed += step.committed.map(String.init) ?? ""
                standing.append("REQTWOP".contains(key) ? key : Character(key.lowercased()))
            }
            let text = committed + (engine.composing.map(String.init) ?? "")
            try #require(Dubeolsik.keys(for: text) == standing, "seed \(seed): '\(text)'")
        }
    }
}
