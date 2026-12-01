import XCTest
@testable import MoMentum

/// Upload audio yang tahan app ditutup: hasil upload disimpan, respons dibaca dengan benar,
/// dan provider memakai uploader dengan kunci per meeting.
final class BackgroundAudioUploaderTests: XCTestCase {

    private func makeStore() -> TransferResultStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("transfer-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return TransferResultStore(directory: dir)
    }

    // MARK: TransferResultStore

    func testStoredResultIsReusedUntilExpired() {
        let store = makeStore()
        let now = Date()
        let body = Data(#"{"upload_url":"https://cdn/a"}"#.utf8)
        store.save(status: 200, data: body, for: "AB12-seg1.m4a", now: now)

        let hit = store.result(for: "AB12-seg1.m4a", now: now.addingTimeInterval(3600))
        XCTAssertEqual(hit?.status, 200)
        XCTAssertEqual(hit?.data, body)
        XCTAssertNil(store.result(for: "AB12-seg1.m4a", now: now.addingTimeInterval(21 * 3600)), "Lewat 20 jam: kirim ulang")
        XCTAssertNil(store.result(for: "lain.m4a", now: now))

        store.remove("AB12-seg1.m4a")
        XCTAssertNil(store.result(for: "AB12-seg1.m4a", now: now))
    }

    // MARK: TransportAudioUploader

    func testAudioUploaderSendsFileWithKeyAndForgetsErrorResponses() async throws {
        let ok = FakeTransport(response: (200, Data(#"{"upload_url":"https://cdn/x"}"#.utf8)))
        let uploader = TransportAudioUploader(transport: ok)
        let url = try await uploader.upload(
            fileURL: URL(fileURLWithPath: "/tmp/rapat.m4a"),
            to: URL(string: "https://api.assemblyai.com/v2/upload")!,
            apiKey: "aai-PALSU",
            key: "seg-1.m4a"
        )
        XCTAssertEqual(url, "https://cdn/x")
        XCTAssertEqual(ok.sentKeys, ["seg-1.m4a"])
        XCTAssertEqual(ok.lastRequest?.value(forHTTPHeaderField: "authorization"), "aai-PALSU")
        XCTAssertTrue(ok.forgottenKeys.isEmpty, "Hasil upload disimpan sampai job dibuat")

        let busy = FakeTransport(response: (503, Data()))
        do {
            _ = try await TransportAudioUploader(transport: busy).upload(
                fileURL: URL(fileURLWithPath: "/tmp/rapat.m4a"),
                to: URL(string: "https://api.assemblyai.com/v2/upload")!,
                apiKey: "aai-PALSU",
                key: "seg-1.m4a"
            )
            XCTFail("Harus gagal")
        } catch TranscriptionError.serverBusy {}
        XCTAssertEqual(busy.forgottenKeys, ["seg-1.m4a"], "Respons error tidak boleh dipakai lagi")

        let offline = FakeTransport(error: TransferError.network("offline"))
        do {
            _ = try await TransportAudioUploader(transport: offline).upload(
                fileURL: URL(fileURLWithPath: "/tmp/rapat.m4a"),
                to: URL(string: "https://api.assemblyai.com/v2/upload")!,
                apiKey: "aai-PALSU",
                key: "seg-1.m4a"
            )
            XCTFail("Harus gagal")
        } catch TranscriptionError.network {}
    }

    // MARK: UploadResponse

    func testUploadResponseParsing() throws {
        XCTAssertEqual(
            try UploadResponse.uploadURL(status: 200, data: Data(#"{"upload_url":"https://cdn/x"}"#.utf8)),
            "https://cdn/x"
        )
        XCTAssertThrowsError(try UploadResponse.uploadURL(status: 401, data: Data())) {
            XCTAssertEqual($0 as? TranscriptionError, .invalidAPIKey)
        }
        XCTAssertThrowsError(try UploadResponse.uploadURL(status: 400, data: Data("bad".utf8))) {
            guard case TranscriptionError.vendor = $0 else { return XCTFail("Harus vendor: \($0)") }
        }
        for status in [429, 500, 503] {
            XCTAssertThrowsError(try UploadResponse.uploadURL(status: status, data: Data())) {
                guard case TranscriptionError.serverBusy = $0 else { return XCTFail("\(status) harus serverBusy: \($0)") }
            }
        }
        XCTAssertThrowsError(try UploadResponse.uploadURL(status: nil, data: Data())) {
            guard case TranscriptionError.network = $0 else { return XCTFail("Harus network: \($0)") }
        }
    }

    // MARK: Provider + uploader

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    private func makeProvider(uploader: FakeUploader) -> AssemblyAITranscriptionProvider {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return AssemblyAITranscriptionProvider(
            apiKeyProvider: { "aai-PALSU" },
            session: URLSession(configuration: config),
            uploader: uploader
        )
    }

    func testProviderUploadsWithMeetingKeyAndForgetsAfterJobCreated() async throws {
        let uploader = FakeUploader(result: .success("https://cdn.assemblyai.com/upload/rapat"))
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/v2/transcript")
            return (200, Data(#"{"id":"job-9","status":"queued"}"#.utf8))
        }

        let jobId = try await makeProvider(uploader: uploader).submit(
            audioFileURL: URL(fileURLWithPath: "/tmp/rapat.m4a"),
            options: TranscriptionOptions(uploadKey: "seg-1.m4a")
        )

        XCTAssertEqual(jobId, "job-9")
        XCTAssertEqual(uploader.uploadedKeys, ["seg-1.m4a"])
        XCTAssertEqual(uploader.forgottenKeys, ["seg-1.m4a"])
    }

    // MARK: Buat job lewat transport (tetap jalan saat app di background)

    private func makeProvider(uploader: FakeUploader, transport: FakeTransport) -> AssemblyAITranscriptionProvider {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return AssemblyAITranscriptionProvider(
            apiKeyProvider: { "aai-PALSU" },
            session: URLSession(configuration: config),
            uploader: uploader,
            transport: transport
        )
    }

    func testCreateTranscriptGoesThroughTransportNotForegroundSession() async throws {
        let uploader = FakeUploader(result: .success("https://cdn.assemblyai.com/upload/rapat"))
        let transport = FakeTransport(response: (200, Data(#"{"id":"job-7","status":"queued"}"#.utf8)))
        // Session foreground tidak boleh dipakai sama sekali.
        MockURLProtocol.requestHandler = { _ in
            XCTFail("createTranscript harus lewat transport, bukan session foreground")
            return (500, Data())
        }

        let jobId = try await makeProvider(uploader: uploader, transport: transport).submit(
            audioFileURL: URL(fileURLWithPath: "/tmp/rapat.m4a"),
            options: TranscriptionOptions(uploadKey: "seg-1.m4a")
        )

        XCTAssertEqual(jobId, "job-7")
        XCTAssertEqual(transport.sentKeys, ["transcript-seg-1.m4a"], "Kunci stabil per meeting: dilanjutkan, bukan dibuat dua kali")
        XCTAssertEqual(transport.lastRequest?.url?.path, "/v2/transcript")
        XCTAssertEqual(transport.lastRequest?.value(forHTTPHeaderField: "authorization"), "aai-PALSU")
        let body = try XCTUnwrap(transport.lastBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual(body["audio_url"] as? String, "https://cdn.assemblyai.com/upload/rapat")
        XCTAssertEqual(transport.forgottenKeys, ["transcript-seg-1.m4a"], "Respons dipakai sekali lalu dilupakan")
        XCTAssertEqual(uploader.forgottenKeys, ["seg-1.m4a"])
    }

    func testCreateTranscriptViaTransportMapsErrors() async {
        let uploader = FakeUploader(result: .success("https://cdn.assemblyai.com/upload/rapat"))

        let busy = FakeTransport(response: (503, Data("sibuk".utf8)))
        do {
            _ = try await makeProvider(uploader: uploader, transport: busy).submit(
                audioFileURL: URL(fileURLWithPath: "/tmp/rapat.m4a"), options: TranscriptionOptions(uploadKey: "seg-1.m4a"))
            XCTFail("Harus gagal")
        } catch {
            guard case TranscriptionError.serverBusy = error else { return XCTFail("Harus serverBusy: \(error)") }
        }
        XCTAssertEqual(busy.forgottenKeys, ["transcript-seg-1.m4a"], "Respons error tidak boleh dipakai lagi saat coba ulang")

        let offline = FakeTransport(error: TransferError.network("offline"))
        do {
            _ = try await makeProvider(uploader: uploader, transport: offline).submit(
                audioFileURL: URL(fileURLWithPath: "/tmp/rapat.m4a"), options: TranscriptionOptions(uploadKey: "seg-1.m4a"))
            XCTFail("Harus gagal")
        } catch {
            guard case TranscriptionError.network = error else { return XCTFail("Harus network: \(error)") }
        }
    }

    func testUploadResultKeptWhenCreatingJobFails() async {
        let uploader = FakeUploader(result: .success("https://cdn.assemblyai.com/upload/rapat"))
        MockURLProtocol.requestHandler = { _ in (500, Data("server error".utf8)) }

        do {
            _ = try await makeProvider(uploader: uploader).submit(
                audioFileURL: URL(fileURLWithPath: "/tmp/rapat.m4a"),
                options: TranscriptionOptions(uploadKey: "seg-1.m4a")
            )
            XCTFail("Harus gagal")
        } catch {}

        XCTAssertTrue(uploader.forgottenKeys.isEmpty, "Hasil upload dipakai lagi saat Coba lagi, tanpa unggah ulang")
    }
}

private final class FakeUploader: AudioUploading {
    let result: Result<String, Error>
    var uploadedKeys: [String] = []
    var forgottenKeys: [String] = []

    init(result: Result<String, Error>) { self.result = result }

    func upload(fileURL: URL, to endpoint: URL, apiKey: String, key: String) async throws -> String {
        uploadedKeys.append(key)
        return try result.get()
    }

    func forget(key: String) { forgottenKeys.append(key) }
}

nonisolated final class FakeTransport: HTTPTransport, @unchecked Sendable {
    var response: (Int, Data)?
    var error: Error?
    var sentKeys: [String] = []
    var forgottenKeys: [String] = []
    var lastRequest: URLRequest?
    var lastBody: Data?

    init(response: (Int, Data)) { self.response = response }
    init(error: Error) { self.error = error }

    func send(_ request: URLRequest, bodyFile: URL, key: String) async throws -> (status: Int, data: Data) {
        sentKeys.append(key)
        lastRequest = request
        lastBody = try? Data(contentsOf: bodyFile)
        if let error { throw error }
        return response!
    }

    func forget(key: String) { forgottenKeys.append(key) }
}
