import AVFoundation
import Foundation
import os

enum AudioMergerError: Error {
    case noSegments
    case exportFailed(String)
}

/// Gabungkan segmen rekaman (15 menit, D8) jadi satu file sementara sebelum upload (D2 = A:
/// satu kali diarization per meeting, bukan per segmen). File sementara dihapus caller setelah
/// upload selesai — lihat `merge(segmentURLs:)` dipanggil dari `MeetingProcessor` (L6).
enum AudioMerger {
    /// Urutan `segmentURLs` menentukan urutan di hasil akhir — caller wajib mengirim sudah
    /// terurut (`Segment.index`), `AudioMerger` tidak mengurutkan ulang.
    static func merge(segmentURLs: [URL]) async throws -> URL {
        guard !segmentURLs.isEmpty else { throw AudioMergerError.noSegments }
        let started = Date()
        Log.merge.info("merge mulai: \(segmentURLs.count, privacy: .public) segmen")

        // Satu segmen (rekaman pendek atau file impor): tidak ada yang digabung, jadi tidak perlu
        // enkode ulang. Cukup salin, dan selesai seketika, juga kalau app baru saja masuk background.
        if segmentURLs.count == 1, let only = segmentURLs.first {
            let copyURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString)-merged.\(only.pathExtension.isEmpty ? "m4a" : only.pathExtension)")
            try FileManager.default.copyItem(at: only, to: copyURL)
            Log.merge.info("merge: satu segmen, disalin tanpa enkode ulang")
            return copyURL
        }

        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw AudioMergerError.exportFailed("Gagal membuat track komposisi")
        }

        var cursor = CMTime.zero
        for url in segmentURLs {
            let asset = AVURLAsset(url: url)
            guard let sourceTrack = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            let duration = try await asset.load(.duration)
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceTrack, at: cursor)
            cursor = CMTimeAdd(cursor, duration)
        }

        let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-merged.m4a")
        do {
            // Passthrough menyambung data AAC tanpa enkode ulang: jauh lebih cepat, jadi lebih mungkin
            // selesai sebelum iOS membekukan app saat layar dikunci. Tidak semua kombinasi format bisa
            // disambung begitu; kalau gagal, jatuh ke enkode ulang (lambat tapi selalu bisa).
            do {
                try await Self.export(composition, preset: AVAssetExportPresetPassthrough, to: outputURL)
                Log.merge.info("merge: passthrough berhasil")
            } catch {
                Log.merge.info("merge: passthrough gagal (\(error.localizedDescription, privacy: .public)), enkode ulang")
                try? FileManager.default.removeItem(at: outputURL)
                try await Self.export(composition, preset: AVAssetExportPresetAppleM4A, to: outputURL)
            }
        } catch {
            let elapsed = Date().timeIntervalSince(started)
            Log.merge.error("merge gagal setelah \(elapsed, format: .fixed(precision: 1), privacy: .public) dtk: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        let elapsed = Date().timeIntervalSince(started)
        Log.merge.info("merge selesai dalam \(elapsed, format: .fixed(precision: 1), privacy: .public) dtk")
        return outputURL
    }

    private static func export(_ asset: AVAsset, preset: String, to url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw AudioMergerError.exportFailed("Gagal membuat export session (\(preset))")
        }
        try await session.export(to: url, as: .m4a)
    }
}
