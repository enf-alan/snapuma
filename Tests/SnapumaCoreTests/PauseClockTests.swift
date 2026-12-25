import CoreMedia
import Testing
@testable import SnapumaCore

@Suite struct PauseClockTests {
    func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
    @Test func leavesOutPauses() {
        var c = PauseClock()
        #expect(c.movieTime(for: t(5)) == nil)
        c.start(at: t(10))
        #expect(c.movieTime(for: t(12))?.seconds == 2)
        c.pause(at: t(13))
        #expect(c.movieTime(for: t(14)) == nil && c.elapsed(at: t(20)).seconds == 3)
        c.resume(at: t(23))
        #expect(c.movieTime(for: t(24))?.seconds == 4 && c.elapsed(at: t(25)).seconds == 5)
        c.pause(at: t(26)); c.pause(at: t(27)); c.resume(at: t(28)); c.resume(at: t(29))
        #expect(c.movieTime(for: t(28))?.seconds == 6)
    }
}
