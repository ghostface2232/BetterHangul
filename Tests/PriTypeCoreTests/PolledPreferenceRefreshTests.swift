import Foundation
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

    @Test("A background read already in flight cannot undo a synchronous refresh")
    func refreshBeatsAnInFlightBackgroundRead() throws {
        let source = OSAllocatedUnfairLock(initialState: false)
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let heldOldValue = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let preference = PolledPreference(interval: 0) {
            let read = source.withLock { $0 }
            // The second read is the background refresh: it holds the old value.
            if reads.withLock({ $0 += 1; return $0 }) == 2 {
                heldOldValue.signal()
                release.wait()
            }
            return read
        }
        #expect(!preference.value)          // read 1, synchronous
        _ = preference.value                // starts read 2 in the background
        try #require(heldOldValue.wait(timeout: .now() + 2) == .success)

        source.withLock { $0 = true }
        #expect(preference.refresh())       // read 3, synchronous: true
        release.signal()

        // Refreshes share one serial queue: once a later one has run, the stale
        // answer has been dealt with.
        let probeReads = OSAllocatedUnfairLock(initialState: 0)
        let probe = PolledPreference(interval: 0) { probeReads.withLock { $0 += 1 }; return false }
        _ = probe.value
        _ = probe.value
        let deadline = Date().addingTimeInterval(2)
        while probeReads.withLock({ $0 }) < 2, Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        try #require(probeReads.withLock { $0 } == 2)

        // `value` answers from the cache, which the stale read must not have touched.
        #expect(preference.value)
    }
}
