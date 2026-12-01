import Foundation

/// Satu ucapan dari satu speaker, hasil diarization. Nama "Transcribed" (bukan "Utterance")
/// supaya tidak bentrok dengan `@Model Utterance` di Models/. `startMs`/`endMs` relatif
/// terhadap awal audio meeting (sama konvensi dengan `Utterance.startMs`/`endMs`).
struct TranscribedUtterance: Sendable, Equatable {
    var speakerLabel: String
    var startMs: Int
    var endMs: Int
    var text: String
}

/// Hasil transkripsi, sepadan dengan `TranscriptResult` di spike Python.
struct TranscriptResult: Sendable, Equatable {
    var provider: String
    var utterances: [TranscribedUtterance]
    /// Durasi audio dalam detik (dari `audio_duration` vendor), untuk catat pemakaian (L7, D7).
    /// `nil` kalau vendor tidak mengembalikannya.
    var audioDurationSeconds: Double?

    init(provider: String, utterances: [TranscribedUtterance], audioDurationSeconds: Double? = nil) {
        self.provider = provider
        self.utterances = utterances
        self.audioDurationSeconds = audioDurationSeconds
    }
}

/// Opsi transkripsi (layar 03: agenda/istilah khusus). Semua opsional kecuali bahasa —
/// vendor pakai heuristik sendiri kalau `maxSpeakersExpected`/`glossaryTerms` kosong.
struct TranscriptionOptions: Sendable, Equatable {
    var languageCode: String
    var maxSpeakersExpected: Int?
    var glossaryTerms: [String]
    /// Kunci stabil per meeting untuk upload: menyambung ke upload yang masih berjalan atau sudah
    /// selesai saat app tertutup. `nil` = upload baru setiap kali.
    var uploadKey: String?

    init(languageCode: String = "id", maxSpeakersExpected: Int? = nil, glossaryTerms: [String] = [], uploadKey: String? = nil) {
        self.languageCode = languageCode
        self.maxSpeakersExpected = maxSpeakersExpected
        self.glossaryTerms = glossaryTerms
        self.uploadKey = uploadKey
    }
}

/// Dipetakan dari hasil vendor supaya `MeetingProcessor` (L6) bisa isi `Meeting.lastErrorKind`
/// tanpa tahu detail vendor.
enum TranscriptionError: Error, Equatable {
    case missingAPIKey
    case invalidAPIKey
    case network(String)
    /// Server vendor sibuk atau bermasalah sementara (408, 429, 5xx). Layak dicoba ulang otomatis.
    case serverBusy(String)
    case vendor(String)
    case unknown(String)
}

/// Kode HTTP yang berarti "coba lagi sebentar lagi", bukan kesalahan permanen.
enum HTTPStatus {
    static func isTemporary(_ status: Int) -> Bool {
        status == 408 || status == 429 || status >= 500
    }
}

/// Kontrak adapter STT. Vendor diganti dengan implementasi baru tanpa mengubah UI/caller.
/// Implementasi pertama: AssemblyAI (lihat docs/architecture.md untuk alasan pemilihan).
/// Dipecah jadi submit + poll (bukan satu `transcribe` blocking) supaya job ID bisa disimpan
/// (`Meeting.providerJobId`) dan polling dilanjutkan setelah app ditutup paksa (L3.2).
protocol TranscriptionProvider {
    func submit(audioFileURL: URL, options: TranscriptionOptions) async throws -> String
    func pollUntilComplete(jobId: String) async throws -> TranscriptResult
    /// D6: hapus transkrip di server vendor setelah hasil tersimpan lokal. Gagal hapus (jaringan,
    /// sudah terhapus, dll.) sengaja tidak melempar — bukan kegagalan proses meeting (L7).
    func deleteTranscript(jobId: String) async
    /// Batalkan upload yang sedang berjalan untuk `key` (meeting dihapus saat diproses).
    /// Default: tidak melakukan apa-apa, untuk provider yang tidak punya upload tertunda.
    func cancelUpload(key: String)
}

extension TranscriptionProvider {
    func cancelUpload(key: String) {}
}
