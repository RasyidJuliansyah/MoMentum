import AVFoundation
import Foundation
import SwiftData

enum AudioImportError: Error, Equatable {
    /// File tidak ditemukan atau izin aksesnya dicabut.
    case unreadable
    /// Bukan audio yang bisa dibaca iOS.
    case unsupportedFormat
    /// File kosong atau berdurasi 0 detik.
    case empty
    /// Ruang penyimpanan iPhone tidak cukup untuk menyalin file.
    case notEnoughSpace
    case copyFailed(String)

    /// Pesan untuk user (Bahasa Indonesia).
    var userMessage: String {
        switch self {
        case .unreadable:
            "File tidak bisa dibuka. Pastikan file masih ada dan MoMentum boleh mengaksesnya, lalu coba lagi."
        case .unsupportedFormat:
            "Format file ini belum didukung. Coba file audio seperti m4a, mp3, atau wav."
        case .empty:
            "File ini kosong atau tidak berisi suara."
        case .notEnoughSpace:
            "Ruang penyimpanan iPhone tidak cukup untuk menyalin file ini. Kosongkan ruang lalu coba lagi."
        case .copyFailed(let detail):
            "File gagal disalin: \(detail)"
        }
    }
}

/// T3: memasukkan file audio dari luar app (Files, iCloud Drive, Voice Memos yang diekspor) sebagai
/// `Meeting` yang siap diproses lewat jalur yang sama dengan rekaman. Hasil impor satu `Segment`
/// (index 0), jadi penggabungan dilewati dan file diunggah apa adanya.
enum AudioImporter {
    /// Ruang cadangan di atas ukuran file: salinan di folder rekaman, lalu salinan lagi di folder upload.
    private static let storageMultiplier: Int64 = 2

    /// - Parameter availableCapacity: ruang kosong dalam byte; bisa diganti di tes.
    /// - Throws: `AudioImportError`. Kalau gagal, tidak ada `Meeting` atau salinan yang tertinggal.
    static func importFile(
        at sourceURL: URL,
        into context: ModelContext,
        now: Date = .now,
        availableCapacity: () -> Int64? = AudioRecorder.systemAvailableCapacity
    ) async throws -> Meeting {
        // URL dari `.fileImporter` harus dibuka lewat security scope; untuk file biasa mengembalikan false.
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        let size = try fileSize(of: sourceURL)
        guard size > 0 else { throw AudioImportError.empty }
        if let capacity = availableCapacity(), capacity < size * storageMultiplier {
            Log.processing.error("impor ditolak: ruang tidak cukup (butuh \(size * storageMultiplier) byte, ada \(capacity))")
            throw AudioImportError.notEnoughSpace
        }

        let ext = sourceURL.pathExtension.lowercased()
        let fileName = "\(UUID().uuidString)-import.\(ext.isEmpty ? "m4a" : ext)"
        let destination = AudioRecorder.segmentsDirectory().appendingPathComponent(fileName)

        Log.processing.info("impor mulai: \(size) byte, ekstensi \(ext)")
        try await copyCoordinated(from: sourceURL, to: destination)

        let duration: Double
        do {
            duration = try await readDuration(of: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            Log.processing.error("impor gagal: \(error)")
            throw error
        }

        let meeting = Meeting(title: defaultTitle(for: sourceURL), createdAt: now, status: .recorded)
        meeting.source = .imported
        meeting.durationSeconds = duration
        meeting.endedAt = now
        let segment = Segment(fileName: fileName, startedAt: now, index: 0)
        segment.durationSeconds = duration
        meeting.segments.append(segment)
        context.insert(meeting)
        try? context.save()
        Log.processing.info("impor selesai: durasi \(String(format: "%.1f", duration)) dtk")
        return meeting
    }

    /// Judul awal dari nama file tanpa ekstensi; user bisa mengubahnya di sheet konteks.
    static func defaultTitle(for url: URL) -> String {
        let name = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? MeetingContextDraft.defaultTitle(for: .now) : name
    }

    private static func fileSize(of url: URL) throws -> Int64 {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let size = values.fileSize else {
            throw AudioImportError.unreadable
        }
        return Int64(size)
    }

    /// Salin lewat `NSFileCoordinator` supaya file iCloud yang belum terunduh diunduh dulu. Berjalan di luar
    /// main actor karena file bisa besar.
    @concurrent
    private static func copyCoordinated(from source: URL, to destination: URL) async throws {
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { readURL in
            do {
                try FileManager.default.copyItem(at: readURL, to: destination)
            } catch {
                copyError = error
            }
        }
        if coordinationError != nil {
            throw AudioImportError.unreadable
        }
        if let copyError {
            try? FileManager.default.removeItem(at: destination)
            throw AudioImportError.copyFailed(copyError.localizedDescription)
        }
    }

    private static func readDuration(of url: URL) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks: [AVAssetTrack]
        let duration: CMTime
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
            duration = try await asset.load(.duration)
        } catch {
            throw AudioImportError.unsupportedFormat
        }
        guard !tracks.isEmpty else { throw AudioImportError.unsupportedFormat }
        let seconds = duration.seconds
        guard seconds.isFinite, seconds > 0 else { throw AudioImportError.empty }
        return seconds
    }
}
