import Testing
import Foundation
@testable import PriTypeCore

@Suite("PriType preferences migration")
struct PriTypePreferencesMigrationTests {

    @Test("A first launch takes PriType's settings and nothing else")
    func copiesSettingsOnly() {
        let legacy: [String: Any] = [
            "com.pritype.toggleKey": 61,
            "com.pritype.hanjaEnabled": false,
            "NSWindow Frame PriTypeSettings": "0 0 640 480 0 0 1512 982 ",
        ]
        let copied = PriTypePreferencesMigration.settingsToCarryOver(from: legacy, into: nil)
        #expect(Set(copied.keys) == ["com.pritype.toggleKey", "com.pritype.hanjaEnabled"])
        #expect(copied["com.pritype.toggleKey"] as? Int == 61)
    }

    @Test("A copy cut short is finished on the next launch, without replacing what it wrote")
    func resumesPartialCopy() {
        let legacy: [String: Any] = [
            "com.pritype.toggleKey": 61,
            "com.pritype.hanjaKeyBinding": "rightOption",
            "com.pritype.toggleExcludedBundleIDs": ["com.parsec.www"],
        ]
        let current: [String: Any] = ["com.pritype.toggleKey": 54]
        let copied = PriTypePreferencesMigration.settingsToCarryOver(from: legacy, into: current)
        #expect(Set(copied.keys) == ["com.pritype.hanjaKeyBinding", "com.pritype.toggleExcludedBundleIDs"])
    }

    @Test("PriType's own completion mark, if it ever had one, is not copied")
    func completionMarkIsNotASetting() {
        let legacy: [String: Any] = [PriTypePreferencesMigration.completedKey: true]
        #expect(PriTypePreferencesMigration.settingsToCarryOver(from: legacy, into: nil).isEmpty)
    }

    @Test("Nothing to copy without PriType")
    func noLegacyDomain() {
        #expect(PriTypePreferencesMigration.settingsToCarryOver(from: nil, into: nil).isEmpty)
    }
}
