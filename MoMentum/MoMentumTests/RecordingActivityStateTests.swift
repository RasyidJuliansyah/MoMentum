import XCTest
@testable import MoMentum

/// Pemetaan data rekaman ke isi Live Activity (layar kunci), tanpa ActivityKit.
final class RecordingActivityStateTests: XCTestCase {
    func testPeakTakesLoudestSampleScaledTo255() {
        // Puncak diambil dari sampel terkeras, lalu dilewatkan kurva yang sama dengan layar rekam.
        let expected = UInt8((WaveformCurve.expand(0.5) * 255).rounded())
        XCTAssertEqual(RecordingActivityState.peak(of: [0.1, 0.5, 0.2][...]), expected)
        XCTAssertEqual(RecordingActivityState.peak(of: [1.0][...]), 255)
        XCTAssertEqual(RecordingActivityState.peak(of: [0.0, 0.0][...]), 0)
    }

    func testPeakOfNoSamplesIsSilence() {
        XCTAssertEqual(RecordingActivityState.peak(of: [Double]()[...]), 0)
    }

    func testPeakClampsOutOfRangeValues() {
        XCTAssertEqual(RecordingActivityState.peak(of: [1.7][...]), 255)
        XCTAssertEqual(RecordingActivityState.peak(of: [-0.3][...]), 0)
    }

    func testAppendKeepsOnlyLatestBars() {
        var bars: [UInt8] = Array(repeating: 10, count: RecordingActivityState.barCount)
        RecordingActivityState.append(77, to: &bars)

        XCTAssertEqual(bars.count, RecordingActivityState.barCount)
        XCTAssertEqual(bars.last, 77, "Batang terbaru di kanan")
        XCTAssertEqual(bars.first, 10)
    }

    func testNewHistoryStartsFlatSoTheStripIsAlwaysFull() {
        let bars = RecordingActivityState.emptyBars()
        XCTAssertEqual(bars.count, RecordingActivityState.barCount)
        XCTAssertTrue(bars.allSatisfy { $0 == 0 })
    }

    func testRunningStateStartsTimerAtNowMinusElapsed() {
        let now = Date(timeIntervalSince1970: 10_000)
        let state = RecordingActivityState.make(bars: [1, 2], elapsed: 125, isPaused: false, now: now)

        XCTAssertEqual(state.timerStart, now.addingTimeInterval(-125))
        XCTAssertNil(state.pausedAt)
        XCTAssertFalse(state.isPaused)
        XCTAssertEqual(state.levels, [1, 2])
    }

    func testPausedStateFreezesTimerAtNow() {
        let now = Date(timeIntervalSince1970: 10_000)
        let state = RecordingActivityState.make(bars: [], elapsed: 60, isPaused: true, now: now)

        XCTAssertEqual(state.timerStart, now.addingTimeInterval(-60))
        XCTAssertEqual(state.pausedAt, now, "Timer sistem berhenti di sini, tanpa pembaruan lanjutan")
        XCTAssertTrue(state.isPaused)
    }

    func testEncodedStateStaysFarBelowActivityKitLimit() throws {
        let state = RecordingActivityState.make(
            bars: Array(repeating: 255, count: RecordingActivityState.barCount),
            elapsed: 7_200, isPaused: false, now: .now
        )
        let size = try JSONEncoder().encode(state).count
        XCTAssertLessThan(size, 1_024, "Batas ActivityKit 4 KB; dijaga jauh di bawahnya")
    }
}
