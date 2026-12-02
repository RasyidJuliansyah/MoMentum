import XCTest
@testable import MoMentum

/// Kurva dan peredaman level suara supaya gelombang terlihat mulus, bukan menyentak.
final class WaveformSmoothingTests: XCTestCase {
    // MARK: Kurva

    func testCurveHidesRoomNoiseAndFillsRangeOfSpeech() {
        XCTAssertEqual(WaveformCurve.expand(0.0), 0, accuracy: 0.0001)
        XCTAssertEqual(WaveformCurve.expand(0.25), 0, accuracy: 0.0001, "Ruangan sepi (±-45 dB) tidak menggerakkan batang")
        XCTAssertEqual(WaveformCurve.expand(0.95), 1, accuracy: 0.0001)
        XCTAssertEqual(WaveformCurve.expand(1.0), 1, accuracy: 0.0001, "Di atas langit-langit tetap 1")
    }

    func testCurveIsMonotonic() {
        var previous = -1.0
        for step in 0...20 {
            let value = WaveformCurve.expand(Double(step) / 20)
            XCTAssertGreaterThanOrEqual(value, previous)
            previous = value
        }
    }

    func testCurveSpreadsSpeechRangeWiderThanLinear() {
        // Bicara biasa: 0,5 sampai 0,85 mentah. Rentang tampilnya harus lebih lebar dari 0,35.
        let spread = WaveformCurve.expand(0.85) - WaveformCurve.expand(0.5)
        XCTAssertGreaterThan(spread, 0.5)
    }

    // MARK: Peredaman

    func testSmoothingRisesFastAndFallsSlowly() {
        let smoothed = WaveformCurve.smooth([0, 1, 0, 0, 0])

        XCTAssertGreaterThan(smoothed[1], 0.5, "Naik cepat supaya suara terasa terdengar")
        XCTAssertGreaterThan(smoothed[2], 0.3, "Turun pelan, tidak jatuh seketika")
        XCTAssertLessThan(smoothed[2], smoothed[1])
        XCTAssertLessThan(smoothed[4], smoothed[3])
    }

    func testSmoothingKeepsCountAndRange() {
        let raw = (0..<50).map { _ in Double.random(in: 0...1) }
        let smoothed = WaveformCurve.smooth(raw)
        XCTAssertEqual(smoothed.count, raw.count)
        XCTAssertTrue(smoothed.allSatisfy { (0...1).contains($0) })
    }

    func testSmoothingOfEmptyAndSilence() {
        XCTAssertTrue(WaveformCurve.smooth([]).isEmpty)
        XCTAssertTrue(WaveformCurve.smooth([0, 0, 0]).allSatisfy { $0 == 0 })
    }

    // MARK: Posisi batang (gulir kontinu)

    func testScrollPositionMovesOneStepBetweenSamples() {
        let width: CGFloat = 300, step: CGFloat = 7, bar: CGFloat = 3
        let atSampleArrival = LiveWaveformLayout.x(ofBar: 2, phase: 0, width: width, step: step, barWidth: bar)
        let beforeNextSample = LiveWaveformLayout.x(ofBar: 2, phase: 1, width: width, step: step, barWidth: bar)

        XCTAssertEqual(atSampleArrival - beforeNextSample, step, accuracy: 0.0001)
    }

    func testPhaseFromTimeIsClampedAndFrozenWhenNotRunning() {
        XCTAssertEqual(LiveWaveformLayout.phase(since: 0.1, interval: 0.2, isRunning: true), 0.5, accuracy: 0.0001)
        XCTAssertEqual(LiveWaveformLayout.phase(since: 0.5, interval: 0.2, isRunning: true), 1, "Sampel terlambat: berhenti di akhir, tidak melompat")
        XCTAssertEqual(LiveWaveformLayout.phase(since: -1, interval: 0.2, isRunning: true), 0)
        XCTAssertEqual(LiveWaveformLayout.phase(since: 0.05, interval: 0.2, isRunning: false), 1, "Dijeda: diam")
    }
}
