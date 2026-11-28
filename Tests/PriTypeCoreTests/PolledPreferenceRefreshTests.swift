import Testing
import os
@testable import PriTypeCore

@Suite("Synchronous preference refresh")
struct PolledPreferenceRefreshTests {
    @Test("Refresh reads immediately and updates the value for cached readers")
    func refreshUpdatesCache() {
        let source = OSAllocatedUnfairLock(initialState: false)
        let preference = PolledPreference(interval: .infinity) { source.withLock { $0 } }
        #expect(!preference.value)

        source.withLock { $0 = true }
        #expect(!preference.value)
        #expect(preference.refresh())

        source.withLock { $0 = false }
        #expect(preference.value)
    }
}
