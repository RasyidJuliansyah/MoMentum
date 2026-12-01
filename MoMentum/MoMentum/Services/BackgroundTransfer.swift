import Foundation
import os

/// Cara mengirim satu permintaan HTTP (dengan body) dan menerima respons utuh. Dipisah supaya provider
/// bisa memakai background session iOS di app dan `URLSession` biasa di tes.
protocol HTTPTransport {
    /// - Parameters:
    ///   - key: stabil untuk permintaan yang sama. Dipakai untuk menyambung ke permintaan yang masih
    ///     berjalan atau sudah selesai saat app tertutup, supaya tidak dikirim (dan dibayar) dua kali.
    ///   - bodyFile: body permintaan sebagai file (background session hanya bisa mengirim dari file).
    /// - Throws: `TransferError.network` kalau koneksi gagal. Status HTTP apa pun dikembalikan apa adanya.
    func send(_ request: URLRequest, bodyFile: URL, key: String) async throws -> (status: Int, data: Data)
    /// Lupakan respons tersimpan setelah dipakai.
    func forget(key: String)
    /// Batalkan permintaan yang berjalan untuk `key`; yang menunggu menerima `TransferError.network`.
    func cancel(key: String)
}

extension HTTPTransport {
    func cancel(key: String) {}
}

enum TransferError: Error, Equatable {
    case network(String)
}

/// `URLSession` biasa: hanya jalan selama app terbuka. Dipakai di tes dan sebagai default provider.
struct ForegroundTransport: HTTPTransport {
    var session: URLSession = .shared

    func send(_ request: URLRequest, bodyFile: URL, key: String) async throws -> (status: Int, data: Data) {
        var request = request
        request.httpBody = try Data(contentsOf: bodyFile)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw TransferError.network("Respons bukan HTTP") }
            return (http.statusCode, data)
        } catch let error as URLError {
            throw TransferError.network(error.localizedDescription)
        }
    }

    func forget(key: String) {}
}

/// Folder kerja background transfer, di Documents supaya bertahan walaupun app ditutup sistem.
enum TransferDirectories {
    static func root() -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("BackgroundTransfers", isDirectory: true)
    }

    static func directory(_ name: String, in root: URL = root()) -> URL {
        let dir = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Nama file aman dari kunci bebas (nama segmen, hash, dsb.).
    static func fileName(for key: String) -> String {
        String(key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }
}

/// Respons yang sudah selesai, disimpan sebagai file sampai dipakai. Kedaluwarsa setelah 20 jam:
/// file audio di AssemblyAI tidak disimpan selamanya (ponytail: angka aman; kalau lewat, kirim ulang).
struct TransferResultStore {
    struct Entry: Codable, Equatable {
        var status: Int
        var body: Data
        var savedAt: Date
    }

    var directory: URL = TransferDirectories.directory("Results")
    var maxAge: TimeInterval = 20 * 3600

    func result(for key: String, now: Date = .now) -> (status: Int, data: Data)? {
        guard let data = try? Data(contentsOf: url(for: key)),
              let entry = try? PropertyListDecoder().decode(Entry.self, from: data),
              now.timeIntervalSince(entry.savedAt) < maxAge
        else { return nil }
        return (entry.status, entry.body)
    }

    func save(status: Int, data: Data, for key: String, now: Date = .now) {
        let entry = Entry(status: status, body: data, savedAt: now)
        if let encoded = try? PropertyListEncoder().encode(entry) {
            try? encoded.write(to: url(for: key), options: .atomic)
        }
    }

    func remove(_ key: String) {
        try? FileManager.default.removeItem(at: url(for: key))
    }

    private func url(for key: String) -> URL {
        directory.appendingPathComponent(TransferDirectories.fileName(for: key) + ".plist")
    }
}

extension Notification.Name {
    /// Satu permintaan background selesai (diposting di main thread). Dipakai untuk melanjutkan proses
    /// meeting saat iOS membangunkan app di latar belakang.
    static let backgroundTransferCompleted = Notification.Name("BackgroundTransferCompleted")
}

/// Background `URLSession`: iOS yang mengirim permintaan, jadi tetap jalan saat layar dikunci, app di
/// belakang, atau app dihentikan sistem. Kalau app sudah tidak berjalan saat selesai, iOS membangunkan
/// app (`AppDelegate`), respons disimpan di `TransferResultStore`, lalu proses meeting dilanjutkan.
///
/// `nonisolated` + kunci: callback `URLSession` datang dari antrean sistem, bukan main thread.
nonisolated final class BackgroundTransfer: NSObject, HTTPTransport, URLSessionDataDelegate, @unchecked Sendable {
    /// Nama lama dipertahankan supaya upload yang dimulai versi sebelumnya tetap tersambung.
    static let sessionIdentifier = "com.skolla.MoMentum.audio-upload"
    static let shared = BackgroundTransfer()

    private let store = TransferResultStore()
    private let lock = NSLock()
    private var responseData: [Int: Data] = [:]
    private var waiters: [String: [CheckedContinuation<(status: Int, data: Data), Error>]] = [:]
    private var finishEventsHandler: (() -> Void)?

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        // Ringkasan Claude untuk meeting panjang bisa beberapa menit tanpa byte balasan.
        configuration.timeoutIntervalForRequest = 15 * 60
        // Upload rekaman panjang di jaringan lambat; iOS yang mengatur pengirimannya.
        configuration.timeoutIntervalForResource = 24 * 3600
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    // MARK: - HTTPTransport

    func send(_ request: URLRequest, bodyFile: URL, key: String) async throws -> (status: Int, data: Data) {
        if let done = store.result(for: key) { return done }
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock { waiters[key, default: []].append(continuation) }
            session.getAllTasks { [self] tasks in
                // Permintaan yang sama masih berjalan (mis. dimulai sebelum app ditutup): cukup tunggu.
                if tasks.contains(where: { $0.taskDescription == key && $0.state == .running }) { return }
                // Bisa jadi selesai di antara pengecekan di atas dan sekarang.
                if let done = store.result(for: key) {
                    resumeWaiters(for: key, with: .success(done))
                    return
                }
                let task = session.uploadTask(with: request, fromFile: bodyFile)
                task.taskDescription = key
                Log.transfer.info("task.resume: task \(task.taskIdentifier, privacy: .public), path \(request.url?.path ?? "-", privacy: .public)")
                task.resume()
            }
        }
    }

    func forget(key: String) {
        store.remove(key)
    }

    func cancel(key: String) {
        Log.transfer.info("cancel: permintaan dibatalkan (meeting dihapus)")
        store.remove(key)
        session.getAllTasks { tasks in
            for task in tasks where task.taskDescription == key { task.cancel() }
        }
        // Yang sedang menunggu jangan digantung sampai task benar-benar berhenti.
        resumeWaiters(for: key, with: .failure(TransferError.network("Dibatalkan")))
    }

    /// Dipanggil `AppDelegate` saat iOS membangunkan app untuk permintaan yang selesai di background.
    func handleEventsForBackgroundSession(completionHandler: @escaping () -> Void) {
        Log.lifecycle.info("handleEventsForBackgroundURLSession: app dibangunkan iOS")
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
        if let error {
            let code = (error as NSError).code
            Log.transfer.error("didCompleteWithError: task \(task.taskIdentifier, privacy: .public), kode \(code, privacy: .public), \(error.localizedDescription, privacy: .public)")
        } else {
            let status = (task.response as? HTTPURLResponse)?.statusCode ?? -1
            Log.transfer.info("didComplete: task \(task.taskIdentifier, privacy: .public), status \(status, privacy: .public), \(data.count, privacy: .public) byte balasan")
        }
        let result: Result<(status: Int, data: Data), Error>
        if let error {
            result = .failure(TransferError.network(error.localizedDescription))
        } else if let http = task.response as? HTTPURLResponse {
            store.save(status: http.statusCode, data: data, for: key)
            result = .success((http.statusCode, data))
        } else {
            result = .failure(TransferError.network("Respons bukan HTTP"))
        }
        resumeWaiters(for: key, with: result)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .backgroundTransferCompleted, object: nil)
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let handler = lock.withLock {
            defer { finishEventsHandler = nil }
            return finishEventsHandler
        }
        DispatchQueue.main.async { handler?() }
    }

    private func resumeWaiters(for key: String, with result: Result<(status: Int, data: Data), Error>) {
        let pending = lock.withLock { waiters.removeValue(forKey: key) } ?? []
        for continuation in pending {
            continuation.resume(with: result)
        }
    }
}
