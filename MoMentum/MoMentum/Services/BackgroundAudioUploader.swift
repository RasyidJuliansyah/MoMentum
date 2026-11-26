import Foundation

/// Mengunggah file audio ke penyedia STT. Dipisah dari `TranscriptionProvider` supaya cara kirim
/// (background session iOS di app, `URLSession` biasa di tes) bisa diganti tanpa mengubah provider.
protocol AudioUploading {
    /// Unggah file dan kembalikan URL file di server vendor (`upload_url` AssemblyAI).
    /// `key` stabil per meeting: dipakai untuk menyambung ke upload yang masih berjalan atau yang
    /// sudah selesai saat app tertutup, supaya file tidak diunggah ulang.
    func upload(fileURL: URL, to endpoint: URL, apiKey: String, key: String) async throws -> String
    /// Lupakan hasil upload yang tersimpan setelah job transkripsi berhasil dibuat.
    func forget(key: String)
}

/// Upload biasa lewat `URLSession` (hanya jalan selama app terbuka). Dipakai di tes dan sebagai default.
struct ForegroundAudioUploader: AudioUploading {
    var session: URLSession = .shared

    func upload(fileURL: URL, to endpoint: URL, apiKey: String, key: String) async throws -> String {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "authorization")
        do {
            let (data, response) = try await session.upload(for: request, fromFile: fileURL)
            return try UploadResponse.uploadURL(status: (response as? HTTPURLResponse)?.statusCode, data: data)
        } catch let error as URLError {
            throw TranscriptionError.network(error.localizedDescription)
        }
    }

    func forget(key: String) {}
}

/// Membaca respons `POST /v2/upload` AssemblyAI.
enum UploadResponse {
    static func uploadURL(status: Int?, data: Data) throws -> String {
        guard let status else { throw TranscriptionError.network("Respons upload bukan HTTP") }
        if status == 401 { throw TranscriptionError.invalidAPIKey }
        if HTTPStatus.isTemporary(status) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranscriptionError.serverBusy("upload gagal (\(status)): \(body.prefix(300))")
        }
        guard status < 400 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw TranscriptionError.vendor("upload gagal (\(status)): \(body.prefix(300))")
        }
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let url = json["upload_url"] as? String
        else {
            throw TranscriptionError.unknown("Respons upload AssemblyAI tidak terbaca")
        }
        return url
    }
}

/// Hasil upload yang sudah selesai, disimpan di `UserDefaults` supaya bertahan walaupun app ditutup
/// sistem saat upload berjalan. Kedaluwarsa setelah 20 jam karena file di AssemblyAI tidak disimpan
/// selamanya (ponytail: angka aman; kalau kedaluwarsa, file cukup diunggah ulang).
struct UploadResultStore {
    var defaults: UserDefaults = .standard
    var maxAge: TimeInterval = 20 * 3600
    static let defaultsKey = "backgroundAudioUploadResults"

    func result(for key: String, now: Date = .now) -> String? {
        guard let entry = all()[key],
              let url = entry["url"] as? String,
              let savedAt = entry["savedAt"] as? Date,
              now.timeIntervalSince(savedAt) < maxAge
        else { return nil }
        return url
    }

    func save(_ url: String, for key: String, now: Date = .now) {
        var entries = all()
        entries[key] = ["url": url, "savedAt": now]
        defaults.set(entries, forKey: Self.defaultsKey)
    }

    func remove(_ key: String) {
        var entries = all()
        entries[key] = nil
        defaults.set(entries, forKey: Self.defaultsKey)
    }

    private func all() -> [String: [String: Any]] {
        defaults.dictionary(forKey: Self.defaultsKey) as? [String: [String: Any]] ?? [:]
    }
}

/// Upload lewat background `URLSession`: iOS yang mengirim file, jadi upload tetap jalan saat layar
/// dikunci, app di belakang, atau app dihentikan sistem. Kalau app sudah tidak berjalan saat upload
/// selesai, iOS membangunkan app (`AppDelegate`) lalu hasilnya disimpan di `UploadResultStore`;
/// `MeetingProcessor` memakainya saat melanjutkan proses, tanpa mengunggah ulang.
///
/// `nonisolated` + kunci: callback `URLSession` datang dari antrean sistem, bukan main thread.
nonisolated final class BackgroundAudioUploader: NSObject, AudioUploading, URLSessionDataDelegate, @unchecked Sendable {
    static let sessionIdentifier = "com.skolla.MoMentum.audio-upload"
    static let shared = BackgroundAudioUploader()

    private let store = UploadResultStore()
    private let lock = NSLock()
    private var responseData: [Int: Data] = [:]
    private var waiters: [String: [CheckedContinuation<String, Error>]] = [:]
    private var finishEventsHandler: (() -> Void)?

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        // Rekaman panjang di jaringan lambat bisa makan waktu lama; iOS yang mengatur pengirimannya.
        configuration.timeoutIntervalForResource = 24 * 3600
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    // MARK: - AudioUploading

    func upload(fileURL: URL, to endpoint: URL, apiKey: String, key: String) async throws -> String {
        if let done = store.result(for: key) { return done }
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock { waiters[key, default: []].append(continuation) }
            session.getAllTasks { [self] tasks in
                // Upload untuk meeting ini masih berjalan (mis. dimulai sebelum app ditutup): cukup tunggu.
                if tasks.contains(where: { $0.taskDescription == key && $0.state == .running }) { return }
                // Bisa jadi selesai di antara pengecekan di atas dan sekarang.
                if let done = store.result(for: key) {
                    resumeWaiters(for: key, with: .success(done))
                    return
                }
                var request = URLRequest(url: endpoint)
                request.httpMethod = "POST"
                request.setValue(apiKey, forHTTPHeaderField: "authorization")
                let task = session.uploadTask(with: request, fromFile: fileURL)
                task.taskDescription = key
                task.resume()
            }
        }
    }

    func forget(key: String) {
        store.remove(key)
    }

    /// Dipanggil `AppDelegate` saat iOS membangunkan app untuk upload yang selesai di background.
    func handleEventsForBackgroundSession(completionHandler: @escaping () -> Void) {
        lock.withLock { finishEventsHandler = completionHandler }
        _ = session // membuat ulang session supaya event dikirim ke delegate ini
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { responseData[dataTask.taskIdentifier, default: Data()].append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let data = lock.withLock { responseData.removeValue(forKey: task.taskIdentifier) } ?? Data()
        guard let key = task.taskDescription else { return }
        let result: Result<String, Error>
        if let error {
            result = .failure(TranscriptionError.network(error.localizedDescription))
        } else {
            result = Result {
                try UploadResponse.uploadURL(status: (task.response as? HTTPURLResponse)?.statusCode, data: data)
            }
        }
        if case .success(let url) = result {
            store.save(url, for: key)
        }
        resumeWaiters(for: key, with: result)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let handler = lock.withLock {
            defer { finishEventsHandler = nil }
            return finishEventsHandler
        }
        DispatchQueue.main.async { handler?() }
    }

    private func resumeWaiters(for key: String, with result: Result<String, Error>) {
        let pending = lock.withLock { waiters.removeValue(forKey: key) } ?? []
        for continuation in pending {
            continuation.resume(with: result)
        }
    }
}
