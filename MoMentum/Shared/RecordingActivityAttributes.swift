import ActivityKit
import Foundation

/// Data Live Activity rekaman. Dipakai app (memulai dan memperbarui) dan extension widget (menggambar),
/// jadi berkas ini menjadi anggota kedua target. Ukuran `ContentState` dijaga kecil (batas ActivityKit 4 KB).
nonisolated struct RecordingActivityAttributes: ActivityAttributes {
    nonisolated struct ContentState: Codable, Hashable {
        /// Riwayat level suara, 0...255, terbaru di akhir. Satu batang per pembaruan.
        var levels: [UInt8]
        var isPaused: Bool
        /// Titik awal timer: `sekarang - durasi terekam`. Timer sistem menghitung sendiri dari sini.
        var timerStart: Date
        /// Saat dijeda, timer berhenti di waktu ini.
        var pausedAt: Date?
    }
}
