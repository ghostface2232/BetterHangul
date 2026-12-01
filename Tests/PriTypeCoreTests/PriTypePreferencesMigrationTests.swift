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

    @Test("Once the app has a setting of its own, PriType's are not copied again")
    func neverOverwrites() {
        let legacy: [String: Any] = ["com.pritype.toggleKey": 61]
        let current: [String: Any] = ["com.pritype.hanjaEnabled": true]
        #expect(PriTypePreferencesMigration.settingsToCarryOver(from: legacy, into: current).isEmpty)
    }

    @Test("A window frame alone does not count as the app's own settings")
    func appKitKeysDoNotBlock() {
        let legacy: [String: Any] = ["com.pritype.toggleKey": 61]
        let current: [String: Any] = ["NSWindow Frame PriTypeSettings": "0 0 640 480 0 0 1512 982 "]
        #expect(PriTypePreferencesMigration.settingsToCarryOver(from: legacy, into: current).count == 1)
    }

    @Test("Nothing to copy without PriType")
    func noLegacyDomain() {
        #expect(PriTypePreferencesMigration.settingsToCarryOver(from: nil, into: nil).isEmpty)
    }
}
