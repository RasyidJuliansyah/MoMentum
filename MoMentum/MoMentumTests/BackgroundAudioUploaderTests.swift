import XCTest
@testable import MoMentum

/// Upload audio yang tahan app ditutup: hasil upload disimpan, respons dibaca dengan benar,
/// dan provider memakai uploader dengan kunci per meeting.
final class BackgroundAudioUploaderTests: XCTestCase {

    private func makeStore() -> UploadResultStore {
        let suite = "upload-tests-\(UUID().uuidString)"
        return UploadResultStore(defaults: UserDefaults(suiteName: suite)!)
    }

    // MARK: UploadResultStore

    func testStoredResultIsReusedUntilExpired() {
        let store = makeStore()
        let now = Date()
        store.save("https://cdn.assemblyai.com/upload/a", for: "seg-1.m4a", now: now)

        XCTAssertEqual(store.result(for: "seg-1.m4a", now: now.addingTimeInterval(3600)), "https://cdn.assemblyai.com/upload/a")
        XCTAssertNil(store.result(for: "seg-1.m4a", now: now.addingTimeInterval(21 * 3600)), "Lewat 20 jam: unggah ulang")
        XCTAssertNil(store.result(for: "lain.m4a", now: now))

        store.remove("seg-1.m4a")
        XCTAssertNil(store.result(for: "seg-1.m4a", now: now))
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
