import Foundation
import SwiftData

enum MeetingStatus: String, Codable {
    case recorded       // direkam
    case queued         // menunggu
    case processing     // diproses
    case done           // selesai
    case failed         // gagal
}

/// Asal audio meeting. Bawaan `recorded` supaya database lama bisa dimigrasi tanpa crash.
enum MeetingSource: String, Codable {
    case recorded       // direkam di app
    case imported       // diimpor dari file
}

/// 4 langkah proses (layar 05/13). D2 = A (satu file utuh), jadi tidak ada langkah
/// "unifyingSpeakers" terpisah — diarization sekali jalan di langkah transcribing.
enum ProcessingStep: String, Codable {
    case saved          // rekaman tersimpan
    case uploaded       // rekaman terunggah
    case transcribing   // transkripsi & pemisahan speaker
    case summarizing    // ringkasan, action items & MoM
}

/// Jenis error terakhir, untuk layar 13 (tombol "Cek API key" kalau invalidAPIKey).
enum ProcessingErrorKind: String, Codable {
    case invalidAPIKey
    case network
    case vendor
    case unknown
}

@Model
final class Meeting {
    var title: String
    var createdAt: Date
    var durationSeconds: Double
    var status: MeetingStatus
    /// Field yang ditambahkan setelah rilis pertama WAJIB punya nilai bawaan di deklarasi (lihat `Segment.index`).
    var source: MeetingSource = MeetingSource.recorded

    // Konteks meeting (layar 03), dipakai sebagai keyword hint STT dan konteks LLM.
    var agenda: String?
    var glossaryTerms: [String] = []
    /// Penanda momen (tombol Tandai), dalam waktu audio (bukan jam dinding — jeda telepon tidak terekam).
    var markerOffsets: [TimeInterval] = []
    /// `nil` berarti rekaman belum ditutup rapi (dipakai untuk pemulihan setelah crash, lihat L2.5).
    var endedAt: Date?

    // Status proses (layar 04/05/13).
    /// ID job transkripsi vendor (D2 = A, satu file per meeting). Dipakai untuk lanjut
    /// polling setelah app ditutup, supaya tidak upload ulang (hemat biaya).
    var providerJobId: String?
    var processingStep: ProcessingStep?
    var lastErrorKind: ProcessingErrorKind?
    /// Pesan error dalam Bahasa Indonesia untuk ditampilkan ke user.
    var lastErrorMessage: String?

    // Hasil olahan, diisi setelah transkripsi/LLM selesai
    var summaryText: String?
    var momText: String?
    /// Topik dan keputusan MoM, daftar terstruktur dari `SummaryProvider` (L6). UI menyusun
    /// teks/Markdown MoM sendiri dari field ini (`Views/Detail/MoMDocument.swift`), bukan `momText`.
    var topics: [String] = []
    var decisions: [String] = []
    /// Waktu proses (transkripsi+ringkasan) selesai — "Diproses 21 Nov, 16:42" (layar 06).
    var processedAt: Date?

    // Pemakaian untuk kartu "Biaya API" di Pengaturan (L7, D7). Diisi `MeetingProcessor` setelah
    // tiap langkah vendor selesai — token LLM dari respons chat completions (`usage.total_tokens`),
    // bukan dihitung manual dari teks.
    var transcriptionAudioSeconds: Double?
    var summaryPromptTokens: Int?
    var summaryCompletionTokens: Int?

    @Relationship(deleteRule: .cascade, inverse: \Segment.meeting)
    var segments: [Segment] = []

    @Relationship(deleteRule: .cascade, inverse: \ActionItem.meeting)
    var actionItems: [ActionItem] = []

    @Relationship(deleteRule: .cascade, inverse: \Speaker.meeting)
    var speakers: [Speaker] = []

    init(title: String, createdAt: Date = .now, status: MeetingStatus = .recorded) {
        self.title = title
        self.createdAt = createdAt
        self.durationSeconds = 0
        self.status = status
    }

    /// Nama tampil untuk label speaker: nama yang diganti user, atau label mentah kalau belum diganti.
    func displayName(for label: String) -> String {
        speakers.first(where: { $0.label == label })?.name ?? label
    }
}
