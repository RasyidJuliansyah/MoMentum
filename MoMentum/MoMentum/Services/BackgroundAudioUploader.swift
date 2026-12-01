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
    /// Batalkan upload yang masih berjalan untuk `key` dan buang hasilnya. Default: tidak ada.
    func cancel(key: String)
}

extension AudioUploading {
    func cancel(key: String) {}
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

/// Upload audio lewat `HTTPTransport`. Di app memakai `BackgroundTransfer.shared`, jadi upload tetap
/// jalan saat layar dikunci atau app ditutup, dan upload yang sudah selesai tidak diulang.
struct TransportAudioUploader: AudioUploading {
    var transport: HTTPTransport

    func upload(fileURL: URL, to endpoint: URL, apiKey: String, key: String) async throws -> String {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "authorization")
        do {
            let (status, data) = try await transport.send(request, bodyFile: fileURL, key: key)
            do {
                return try UploadResponse.uploadURL(status: status, data: data)
            } catch {
                // Respons error jangan dipakai lagi: Coba lagi harus mengirim ulang.
                transport.forget(key: key)
                throw error
            }
        } catch TransferError.network(let message) {
            throw TranscriptionError.network(message)
        }
    }

    func forget(key: String) {
        transport.forget(key: key)
    }

    func cancel(key: String) {
        transport.cancel(key: key)
    }
}

extension TransportAudioUploader {
    /// Uploader app: background session iOS.
    static let background = TransportAudioUploader(transport: BackgroundTransfer.shared)
}
