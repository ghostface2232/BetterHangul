import Foundation
import Testing

@Suite("Localization")
struct LocalizationTests {
    private static let core = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/PriTypeCore")

    @Test("Every key L10n asks for exists in every language")
    func everyKeyIsTranslated() throws {
        let source = try String(contentsOf: Self.core.appendingPathComponent("L10n.swift"), encoding: .utf8)
        let keys = Set(source.matches(of: /localized\("([^"]+)"\)/).map { String($0.1) })
        #expect(!keys.isEmpty)
        for language in ["en", "ko"] {
            let table = try translations(for: language)
            let missing = keys.subtracting(table.keys).sorted()
            #expect(missing.isEmpty, "\(language) is missing \(missing)")
        }
    }

    @Test("Korean and English have the same keys and object placeholder counts")
    func translationsAgree() throws {
        let korean = try translations(for: "ko")
        let english = try translations(for: "en")
        let koreanKeys = Set(korean.keys)
        let englishKeys = Set(english.keys)
        let missingInKorean = englishKeys.subtracting(koreanKeys).sorted()
        let missingInEnglish = koreanKeys.subtracting(englishKeys).sorted()
        #expect(missingInKorean.isEmpty, "ko is missing \(missingInKorean)")
        #expect(missingInEnglish.isEmpty, "en is missing \(missingInEnglish)")

        for key in koreanKeys.intersection(englishKeys).sorted() {
            let koreanText = try #require(korean[key])
            let englishText = try #require(english[key])
            #expect(objectPlaceholderCount(in: koreanText) == objectPlaceholderCount(in: englishText),
                    "\(key) has different %@ placeholder counts")
        }
    }

    private func translations(for language: String) throws -> [String: String] {
        let url = Self.core.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    private func objectPlaceholderCount(in text: String) -> Int {
        text.matches(of: /%%|%@/).filter { $0.output == "%@" }.count
    }
}
