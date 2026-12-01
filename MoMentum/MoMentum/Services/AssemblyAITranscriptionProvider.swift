import Foundation
import os

/// Implementasi `TranscriptionProvider` untuk AssemblyAI. Tanpa SDK, pakai `URLSession`.
/// Alur dan field request mengikuti spike (`spike/stt/stt_spike/providers/assemblyai.py`),
/// dicek ulang ke dokumentasi resmi 24 Nov 2026:
/// https://www.assemblyai.com/docs/pre-recorded-audio/label-speakers
/// https://www.assemblyai.com/docs/api-reference/transcripts/submit
final class AssemblyAITranscriptionProvider: TranscriptionProvider {
    private let baseURL: URL
    private let apiKeyProvider: () -> String?
    private let session: URLSession
    private let uploader: AudioUploading
    /// Dipakai untuk membuat job. App memakai background session; `nil` = `session` biasa (tes lama).
    private let transport: HTTPTransport?

    /// - Parameter uploader: cara mengirim file audio. App memakai `TransportAudioUploader.background`
    ///   (tetap jalan saat layar dikunci); default `ForegroundAudioUploader` dengan `session` yang sama.
    init(
        baseURL: URL = URL(string: "https://api.assemblyai.com")!,
        apiKeyProvider: @escaping () -> String? = { KeychainStore.get(.assemblyAIAPIKey) },
        session: URLSession = .shared,
        uploader: AudioUploading? = nil,
        transport: HTTPTransport? = nil
    ) {
        self.baseURL = baseURL
        self.apiKeyProvider = apiKeyProvider
        self.session = session
        self.uploader = uploader ?? ForegroundAudioUploader(session: session)
        self.transport = transport
    }

    // MARK: - Submit (upload + buat job)

    func submit(audioFileURL: URL, options: TranscriptionOptions) async throws -> String {
        guard let apiKey = apiKeyProvider(), !apiKey.isEmpty else {
            throw TranscriptionError.missingAPIKey
        }

        let key = options.uploadKey ?? UUID().uuidString
        return try await withNetworkErrorMapping {
            // Upload dari file (bukan `Data` di memori); lewat `uploader` supaya bisa jalan di background.
            let uploadURL = try await uploader.upload(
                fileURL: audioFileURL,
                to: baseURL.appendingPathComponent("/v2/upload"),
                apiKey: apiKey,
                key: key
            )
            let jobId = try await createTranscript(audioURL: uploadURL, options: options, apiKey: apiKey)
            uploader.forget(key: key)
            return jobId
        }
    }

    func cancelUpload(key: String) {
        uploader.cancel(key: key)
    }

    private func createTranscript(audioURL: String, options: TranscriptionOptions, apiKey: String) async throws -> String {
        var body: [String: Any] = [
            "audio_url": audioURL,
            // Bahasa Indonesia hanya didukung universal-2 (model terbaru belum). Model ditulis jelas
            // karena default vendor bisa berbeda antar akun: https://www.assemblyai.com/llms/models.md
            "speech_models": ["universal-2"],
            "speaker_labels": true,
            "language_code": options.languageCode,
        ]
        if let maxSpeakers = options.maxSpeakersExpected {
            body["speaker_options"] = ["max_speakers_expected": maxSpeakers]
        }
        if !options.glossaryTerms.isEmpty {
            // keyterms_prompt: field terbaru untuk istilah khusus (menggantikan word_boost),
            // lihat https://www.assemblyai.com/docs/speech-to-text/pre-recorded-audio/custom-vocabulary
            body["keyterms_prompt"] = options.glossaryTerms
        }

        var request = URLRequest(url: baseURL.appendingPathComponent("/v2/transcript"))
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let bodyData = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])

        Log.transfer.info("createTranscript: kirim")
        let data: Data
        if let transport {
            // Lewat background session: tetap jalan walau app masuk background. Kunci stabil per
            // meeting, jadi permintaan yang terputus disambung, bukan membuat job (dan biaya) ganda.
            let key = "transcript-" + (options.uploadKey ?? UUID().uuidString)
            let bodyFile = TransferDirectories.directory("Bodies").appendingPathComponent(key + ".json")
            try bodyData.write(to: bodyFile, options: .atomic)
            defer { try? FileManager.default.removeItem(at: bodyFile) }
            let status: Int
            do {
                (status, data) = try await transport.send(request, bodyFile: bodyFile, key: key)
            } catch TransferError.network(let message) {
                Log.transfer.error("createTranscript gagal (jaringan): \(message, privacy: .public)")
                throw TranscriptionError.network(message)
            }
            // Respons sudah sampai: jangan dipakai lagi, supaya "Coba lagi" membuat permintaan baru.
            transport.forget(key: key)
            Log.transfer.info("createTranscript: status \(status, privacy: .public)")
            try Self.checkStatus(status, data: data, context: "buat transkrip")
        } else {
            request.httpBody = bodyData
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                Log.transfer.error("createTranscript gagal: kode \((error as NSError).code, privacy: .public), \(error.localizedDescription, privacy: .public)")
                throw error
            }
            Log.transfer.info("createTranscript: status \((response as? HTTPURLResponse)?.statusCode ?? -1, privacy: .public)")
            try Self.checkResponse(response, data: data, context: "buat transkrip")
        }

        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let jobId = json["id"] as? String
        else {
            throw TranscriptionError.unknown("Respons buat transkrip AssemblyAI tidak terbaca")
        }
        return jobId
    }

    // MARK: - Polling

    /// Batas vendor: 60 request/menit per transkrip (lihat spike), jadi interval 10 detik aman.
    private static let pollInterval: UInt64 = 10 * 1_000_000_000

    func pollUntilComplete(jobId: String) async throws -> TranscriptResult {
        guard let apiKey = apiKeyProvider(), !apiKey.isEmpty else {
            throw TranscriptionError.missingAPIKey
        }

        return try await withNetworkErrorMapping {
            while true {
                let (status, json) = try await fetchStatus(jobId: jobId, apiKey: apiKey)
                switch status {
                case "completed":
                    return Self.parseResult(json: json)
                case "error":
                    let message = (json["error"] as? String) ?? "Transkripsi gagal tanpa detail"
                    throw TranscriptionError.vendor(message)
                default:
                    try await Task.sleep(nanoseconds: Self.pollInterval)
                }
            }
        }
    }

    private func fetchStatus(jobId: String, apiKey: String) async throws -> (String, [String: Any]) {
        var request = URLRequest(url: baseURL.appendingPathComponent("/v2/transcript/\(jobId)"))
        request.setValue(apiKey, forHTTPHeaderField: "authorization")

        let (data, response) = try await session.data(for: request)
        try Self.checkResponse(response, data: data, context: "polling")

        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let status = json["status"] as? String
        else {
            throw TranscriptionError.unknown("Respons polling AssemblyAI tidak terbaca")
        }
        return (status, json)
    }

    private static func parseResult(json: [String: Any]) -> TranscriptResult {
        let rawUtterances = (json["utterances"] as? [[String: Any]]) ?? []
        let utterances = rawUtterances.compactMap { u -> TranscribedUtterance? in
            guard
                let speaker = u["speaker"] as? String,
                let start = u["start"] as? Int,
                let end = u["end"] as? Int,
                let text = u["text"] as? String
            else { return nil }
            return TranscribedUtterance(speakerLabel: speaker, startMs: start, endMs: end, text: text)
        }
        // audio_duration: detik (Int/Double tergantung respons), dipakai catat pemakaian (L7, D7).
        let audioDuration = (json["audio_duration"] as? Double) ?? (json["audio_duration"] as? Int).map(Double.init)
        return TranscriptResult(provider: "assemblyai", utterances: utterances, audioDurationSeconds: audioDuration)
    }

    // MARK: - Hapus (D6)

    func deleteTranscript(jobId: String) async {
        guard let apiKey = apiKeyProvider(), !apiKey.isEmpty else { return }
        var request = URLRequest(url: baseURL.appendingPathComponent("/v2/transcript/\(jobId)"))
        request.httpMethod = "DELETE"
        request.setValue(apiKey, forHTTPHeaderField: "authorization")
        _ = try? await session.data(for: request)
    }

    // MARK: - Error mapping

    /// Membungkus panggilan `URLSession` supaya `URLError` (offline, timeout, dsb.) dipetakan
    /// ke `.network`, bukan dibiarkan jadi error Foundation mentah.
    private func withNetworkErrorMapping<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as TranscriptionError {
            throw error
        } catch let error as URLError {
            throw TranscriptionError.network(error.localizedDescription)
        }
    }

    private static func checkResponse(_ response: URLResponse, data: Data, context: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw TranscriptionError.network("Respons \(context) bukan HTTP")
        }
        try checkStatus(http.statusCode, data: data, context: context)
    }

    private static func checkStatus(_ status: Int, data: Data, context: String) throws {
        guard status != 401 else {
            throw TranscriptionError.invalidAPIKey
        }
        if HTTPStatus.isTemporary(status) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranscriptionError.serverBusy("\(context) gagal (\(status)): \(body.prefix(300))")
        }
        guard status < 400 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranscriptionError.vendor("\(context) gagal (\(status)): \(body.prefix(300))")
        }
    }
}
