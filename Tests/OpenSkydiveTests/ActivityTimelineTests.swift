import Foundation
import Testing
@testable import OpenSkydiveCore

@Suite("Activity timeline")
struct ActivityTimelineTests {
    @Test func overlappingAndExpiredSlices() {
        let trace = ActivityTimeline()
        let width = UInt64(ActivityTimeline.sliceNS)
        trace.record(.localDecode, from: 6 * width, to: 8 * width + 1)
        trace.record(.screenshot, from: 7 * width, to: 7 * width + 1)
        #expect(Array(trace.snapshot(at: 8 * width).masks.suffix(3)) == [
            ActivityLane.localDecode.mask,
            ActivityLane.localDecode.mask | ActivityLane.screenshot.mask,
            ActivityLane.localDecode.mask
        ])
        let later = UInt64(ActivityTimeline.capacity + 7) * width
        trace.record(.apiStream, from: later, to: later)
        trace.record(.screenshot, from: 7 * width, to: 7 * width)
        let masks = trace.snapshot(at: later + 2 * width).masks
        #expect(masks.filter { $0 != 0 } == [ActivityLane.apiStream.mask])
    }

    @Test func simultaneousRequestsRemainIndependent() {
        let trace = ActivityTimeline()
        let first = trace.begin(.apiWait)
        let second = trace.begin(.apiWait)
        trace.end(first)
        let future = DispatchTime.now().uptimeNanoseconds + UInt64(ActivityTimeline.sliceNS * 2)
        #expect(trace.snapshot(at: future).masks.last == ActivityLane.apiWait.mask)
        trace.end(second)
        #expect(trace.snapshot(at: future).masks.last == 0)
    }
}
