import Foundation

/// Pemetaan data rekaman ke isi Live Activity di layar kunci. Murni (tanpa ActivityKit), jadi bisa dites.
nonisolated enum RecordingActivityState {
    /// Jumlah batang di kartu. Satu batang per pembaruan: 30 batang = jendela 30 detik pada laju 1 detik.
    static let barCount = 30

    static func emptyBars() -> [UInt8] {
        Array(repeating: 0, count: barCount)
    }

    /// Nilai puncak dari sampel (0...1) yang masuk sejak pembaruan terakhir, diskalakan ke 0...255.
    /// Puncak (bukan rerata) supaya suara pendek tetap terlihat di jendela waktu yang panjang.
    static func peak(of samples: ArraySlice<Double>) -> UInt8 {
        guard let loudest = samples.max() else { return 0 }
        // Kurva yang sama dengan layar rekam, supaya suara bicara terlihat jelas di layar kunci.
        return UInt8((WaveformCurve.expand(loudest) * 255).rounded())
    }

    /// Tambah batang terbaru di kanan, buang yang tertua.
    static func append(_ bar: UInt8, to bars: inout [UInt8]) {
        bars.append(bar)
        if bars.count > barCount { bars.removeFirst(bars.count - barCount) }
    }

    /// Timer sistem menghitung sendiri dari `timerStart`; saat jeda berhenti di `pausedAt`.
    static func make(bars: [UInt8], elapsed: TimeInterval, isPaused: Bool, now: Date) -> RecordingActivityAttributes.ContentState {
        RecordingActivityAttributes.ContentState(
            levels: bars,
            isPaused: isPaused,
            timerStart: now.addingTimeInterval(-elapsed),
            pausedAt: isPaused ? now : nil
        )
    }
}
