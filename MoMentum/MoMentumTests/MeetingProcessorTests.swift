import XCTest
import SwiftData
@testable import MoMentum

// L6.4: urutan status alur normal, gagal -> .failed dengan jenis error benar,
// coba lagi melanjutkan dari langkah gagal, offline -> .queued.
final class MeetingProcessorTests: XCTestCase {

    private func makeInMemoryContext() throws -> ModelContext {
        let schema = Schema([Meeting.self, Segment.self, Utterance.self, ActionItem.self, Speaker.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    /// File WAV PCM valid di `AudioRecorder.segmentsDirectory()` — `AudioMerger` (dipanggil
    /// `uploadStep`) butuh file sungguhan yang bisa dibaca `AVURLAsset`.
    private func writeValidSegmentFile(named fileName: String) throws {
        let url = AudioRecorder.segmentsDirectory().appendingPathComponent(fileName)
        let sampleRate: UInt32 = 8_000
        let sampleCount = sampleRate
        let dataSize = sampleCount * 2
        var header = Data()
        header.append(contentsOf: Array("RIFF".utf8))
        header.append(contentsOf: withUnsafeBytes(of: UInt32(36 + dataSize).littleEndian, Array.init))
        header.append(contentsOf: Array("WAVE".utf8))
        header.append(contentsOf: Array("fmt ".utf8))
        header.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian, Array.init))
        header.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian, Array.init))
        header.append(contentsOf: withUnsafeBytes(of: UInt16(1).littleEndian, Array.init))
        header.append(contentsOf: withUnsafeBytes(of: sampleRate.littleEndian, Array.init))
        header.append(contentsOf: withUnsafeBytes(of: (sampleRate * 2).littleEndian, Array.init))
        header.append(contentsOf: withUnsafeBytes(of: UInt16(2).littleEndian, Array.init))
        header.append(contentsOf: withUnsafeBytes(of: UInt16(16).littleEndian, Array.init))
        header.append(contentsOf: Array("data".utf8))
        header.append(contentsOf: withUnsafeBytes(of: dataSize.littleEndian, Array.init))
        header.append(Data(repeating: 0, count: Int(dataSize)))
        try header.write(to: url)
    }

    private func makeMeetingWithSegment(in context: ModelContext, title: String) throws -> Meeting {
        let meeting = Meeting(title: title)
        meeting.endedAt = .now
        let fileName = "\(UUID().uuidString)-seg1.wav"
        try writeValidSegmentFile(named: fileName)
        let segment = Segment(fileName: fileName, index: 0)
        meeting.segments.append(segment)
        context.insert(meeting)
        return meeting
    }

    /// Polling sederhana sampai kondisi terpenuhi atau timeout — `MeetingProcessor.process`
    /// jalan di `Task` terpisah tanpa API "tunggu selesai" eksplisit.
    private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    // MARK: - Alur normal

    func testNormalFlowGoesThroughAllStepsToDone() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Daily Standup")

        let transcription = FakeTranscriptionProvider(submitResult: .success("job-1"), pollResult: .success(
            TranscriptResult(provider: "fake", utterances: [
                TranscribedUtterance(speakerLabel: "A", startMs: 0, endMs: 1000, text: "Halo"),
            ])
        ))
        let summary = FakeSummaryProvider(result: .success(
            SummaryResult(summaryText: "Ringkasan.", topics: ["Topik A"], decisions: ["Keputusan A"], actionItems: [
                SummaryActionItem(task: "Kerjakan X", pic: "Speaker 1", dueDate: nil),
            ])
        ))
        let processor = MeetingProcessor(
            modelContext: context, transcriptionProvider: transcription, summaryProvider: summary,
            notifier: { _, _ in }
        )

        processor.process(meeting)
        await waitUntil { meeting.status == .done }

        XCTAssertEqual(meeting.status, .done)
        XCTAssertEqual(meeting.processingStep, .summarizing)
        XCTAssertEqual(meeting.providerJobId, "job-1")
        XCTAssertEqual(meeting.summaryText, "Ringkasan.")
        XCTAssertEqual(meeting.topics, ["Topik A"])
        XCTAssertEqual(meeting.actionItems.count, 1)
        XCTAssertNotNil(meeting.processedAt)
    }

    // MARK: - D6: hapus transkrip di vendor setelah tersimpan lokal

    func testDeleteTranscriptCalledAfterSuccessfulTranscription() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Daily Standup")

        let transcription = FakeTranscriptionProvider(submitResult: .success("job-1"), pollResult: .success(
            TranscriptResult(provider: "fake", utterances: [TranscribedUtterance(speakerLabel: "A", startMs: 0, endMs: 500, text: "halo")])
        ))
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in })

        processor.process(meeting)
        await waitUntil { meeting.status == .done }

        XCTAssertEqual(transcription.deleteCallCount, 1)
    }

    // MARK: - Gagal -> .failed dengan jenis error benar

    func testVendorErrorDuringTranscriptionMarksFailedWithVendorKind() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Retro")

        let transcription = FakeTranscriptionProvider(
            submitResult: .success("job-1"),
            pollResult: .failure(TranscriptionError.vendor("audio tidak valid"))
        )
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in })

        processor.process(meeting)
        await waitUntil { meeting.status == .failed }

        XCTAssertEqual(meeting.status, .failed)
        XCTAssertEqual(meeting.lastErrorKind, .vendor)
        XCTAssertEqual(meeting.lastErrorMessage, "audio tidak valid")
    }

    func testInvalidAPIKeyDuringUploadMarksFailedWithInvalidAPIKeyKind() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Weekly Sync")

        let transcription = FakeTranscriptionProvider(submitResult: .failure(TranscriptionError.invalidAPIKey), pollResult: .success(TranscriptResult(provider: "fake", utterances: [])))
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in })

        processor.process(meeting)
        await waitUntil { meeting.status == .failed }

        XCTAssertEqual(meeting.status, .failed)
        XCTAssertEqual(meeting.lastErrorKind, .invalidAPIKey)
    }

    // MARK: - Coba lagi melanjutkan dari langkah gagal

    func testRetryResumesFromFailedStepWithoutReupload() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Sprint Planning")

        var submitCallCount = 0
        let transcription = FakeTranscriptionProvider(
            submitResult: .success("job-1"),
            pollResult: .failure(TranscriptionError.vendor("timeout polling")),
            onSubmit: { submitCallCount += 1 }
        )
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in })

        processor.process(meeting)
        await waitUntil { meeting.status == .failed }
        XCTAssertEqual(submitCallCount, 1, "submit (upload) terjadi sekali di percobaan pertama")

        transcription.pollResult = .success(TranscriptResult(provider: "fake", utterances: [
            TranscribedUtterance(speakerLabel: "A", startMs: 0, endMs: 500, text: "halo"),
        ]))
        processor.retry(meeting)
        await waitUntil { meeting.status == .done }

        XCTAssertEqual(meeting.status, .done)
        XCTAssertEqual(submitCallCount, 1, "retry tidak upload ulang karena sudah .uploaded")
    }

    // MARK: - Offline -> .queued

    func testNetworkErrorDuringUploadMarksQueued() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Kickoff")

        let transcription = FakeTranscriptionProvider(submitResult: .failure(TranscriptionError.network("offline")), pollResult: .success(TranscriptResult(provider: "fake", utterances: [])))
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in }, retryDelays: [])

        processor.process(meeting)
        await waitUntil { meeting.status == .queued }

        XCTAssertEqual(meeting.status, .queued)
        XCTAssertNil(meeting.lastErrorKind, "offline tidak dianggap error permanen")
    }

    // MARK: - Generate ulang gagal lalu Coba lagi

    /// Bug: meeting dengan `processingStep == .summarizing` yang gagal saat generate ulang tidak
    /// menjalankan langkah apa pun saat Coba lagi, sehingga tertahan di `.processing`.
    func testRetryAfterFailedRegenerateRunsSummaryAgain() async throws {
        let context = try makeInMemoryContext()
        let meeting = Meeting(title: "Retro")
        meeting.endedAt = .now
        meeting.processingStep = .summarizing
        meeting.status = .failed
        context.insert(meeting)

        let transcription = FakeTranscriptionProvider(submitResult: .success("x"), pollResult: .failure(TranscriptionError.unknown("tidak boleh dipanggil")))
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "Baru.", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in })

        processor.retry(meeting)
        await waitUntil { meeting.status == .done }

        XCTAssertEqual(meeting.status, .done)
        XCTAssertEqual(meeting.summaryText, "Baru.")
    }

    func testEmptyRecordingFailsWithClearMessage() async throws {
        let context = try makeInMemoryContext()
        let meeting = Meeting(title: "Kosong")
        meeting.endedAt = .now
        context.insert(meeting)
        let processor = MeetingProcessor(
            modelContext: context,
            transcriptionProvider: FakeTranscriptionProvider(submitResult: .success("x"), pollResult: .failure(TranscriptionError.unknown(""))),
            summaryProvider: FakeSummaryProvider(result: .failure(SummaryError.unknown(""))),
            notifier: { _, _ in }
        )

        processor.process(meeting)
        await waitUntil { meeting.status == .failed }

        XCTAssertEqual(meeting.status, .failed)
        XCTAssertTrue(meeting.lastErrorMessage?.contains("Rekaman kosong") ?? false)
    }

    // MARK: - Upload terputus lalu Coba lagi

    /// File gabungan disimpan sampai job transkripsi dibuat, supaya upload background bisa membacanya
    /// dan "Coba lagi" tidak menggabung ulang; setelah berhasil, file dihapus.
    func testMergedFileKeptAfterNetworkFailureAndRemovedAfterSuccess() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Rapat panjang")
        let key = try XCTUnwrap(MeetingProcessor.uploadKey(for: meeting))
        let mergedURL = MeetingProcessor.pendingUploadsDirectory().appendingPathComponent("\(key)-merged.m4a")

        let transcription = FakeTranscriptionProvider(
            submitResult: .failure(TranscriptionError.network("koneksi terputus")),
            pollResult: .success(TranscriptResult(provider: "fake", utterances: []))
        )
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in }, retryDelays: [])

        processor.process(meeting)
        await waitUntil { meeting.status == .queued }
        XCTAssertEqual(meeting.status, .queued)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mergedURL.path), "File gabungan disimpan untuk dicoba lagi")
        XCTAssertEqual(transcription.lastOptions?.uploadKey, key)

        transcription.submitResult = .success("job-1")
        processor.process(meeting)
        await waitUntil { meeting.status == .done }
        XCTAssertEqual(meeting.status, .done)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mergedURL.path), "File gabungan dihapus setelah job dibuat")
    }

    // MARK: - Percobaan ulang otomatis (gangguan sesaat)

    /// Sinyal putus sesaat saat polling transkripsi tidak boleh menghentikan proses: dicoba ulang
    /// otomatis, tanpa upload ulang, sampai selesai.
    func testTransientPollingErrorIsRetriedAutomatically() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Rapat panjang")
        var submitCount = 0
        let transcription = FakeTranscriptionProvider(
            submitResult: .success("job-1"),
            pollResult: .failure(TranscriptionError.network("sinyal putus")),
            onSubmit: { submitCount += 1 }
        )
        transcription.onPoll = { attempt in
            if attempt == 2 { transcription.pollResult = .success(TranscriptResult(provider: "fake", utterances: [])) }
        }
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "OK", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(
            modelContext: context, transcriptionProvider: transcription, summaryProvider: summary,
            notifier: { _, _ in }, retryDelays: [.zero, .zero, .zero]
        )

        processor.process(meeting)
        await waitUntil { meeting.status == .done || meeting.status == .queued || meeting.status == .failed }

        XCTAssertEqual(meeting.status, .done)
        XCTAssertEqual(submitCount, 1, "Tidak upload ulang")
        XCTAssertEqual(transcription.pollCount, 2)
    }

    /// Server ringkasan sibuk (429/5xx/529) dicoba ulang otomatis; kalau tetap sibuk, gagal dengan
    /// pesan yang jelas dan transkrip tetap tersimpan.
    func testServerBusyRetriedThenFailsWithClearMessage() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Rapat panjang")
        let transcription = FakeTranscriptionProvider(
            submitResult: .success("job-1"),
            pollResult: .success(TranscriptResult(provider: "fake", utterances: []))
        )
        let summary = FakeSummaryProvider(result: .failure(SummaryError.serverBusy("Ringkasan gagal (529): Overloaded")))
        let processor = MeetingProcessor(
            modelContext: context, transcriptionProvider: transcription, summaryProvider: summary,
            notifier: { _, _ in }, retryDelays: [.zero, .zero]
        )

        processor.process(meeting)
        await waitUntil { meeting.status == .failed }

        XCTAssertEqual(meeting.status, .failed)
        XCTAssertEqual(summary.callCount, 3, "1 percobaan + 2 ulang")
        XCTAssertEqual(meeting.processingStep, .transcribing, "Transkrip tersimpan, Coba lagi hanya mengulang ringkasan")
        XCTAssertTrue(meeting.lastErrorMessage?.contains("sibuk") ?? false, meeting.lastErrorMessage ?? "")
    }

    // MARK: - Background task iOS

    /// Bug: handler background task melapor selesai ke iOS sebelum proses berjalan, jadi app langsung
    /// dibekukan lagi. `waitUntilIdle` baru selesai setelah meeting selesai diproses.
    func testWaitUntilIdleReturnsAfterProcessingFinishes() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Rapat")
        let transcription = FakeTranscriptionProvider(
            submitResult: .success("job-1"),
            pollResult: .success(TranscriptResult(provider: "fake", utterances: []))
        )
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "OK", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in })

        processor.process(meeting)
        await processor.waitUntilIdle(pollInterval: .milliseconds(10))

        XCTAssertEqual(meeting.status, .done)
    }
    // MARK: - Hapus meeting yang sedang diproses

    /// Meeting macet di polling (server tidak pernah selesai): hapus harus membatalkan proses, bukan
    /// menunggu, dan tidak boleh menyentuh model yang sudah terhapus.
    func testCancelAndDeleteWhilePollingStopsProcessAndRemovesMeeting() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Macet")
        let transcription = HangingTranscriptionProvider(hangIn: .poll)
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in }, retryDelays: [.zero])

        processor.process(meeting)
        await waitUntil { transcription.pollStarted }
        XCTAssertTrue(transcription.pollStarted)

        await processor.cancelAndDelete(meeting)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 0)
        await processor.waitUntilIdle()
    }

    /// Meeting macet di upload: kunci upload dikirim ke provider supaya task background ikut dibatalkan.
    func testCancelAndDeleteDuringUploadCancelsUploadByKey() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Upload macet")
        let expectedKey = MeetingProcessor.uploadKey(for: meeting)
        let transcription = HangingTranscriptionProvider(hangIn: .submit)
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in }, retryDelays: [.zero])

        processor.process(meeting)
        await waitUntil { transcription.submitStarted }
        XCTAssertTrue(transcription.submitStarted)

        await processor.cancelAndDelete(meeting)

        XCTAssertEqual(transcription.cancelledKeys, [expectedKey].compactMap { $0 })
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 0)
    }

    /// Meeting yang belum jalan (antre) atau sudah gagal tetap bisa dihapus lewat jalur yang sama.
    func testCancelAndDeleteIdleMeetingJustDeletesIt() async throws {
        let context = try makeInMemoryContext()
        let meeting = try makeMeetingWithSegment(in: context, title: "Tidak jalan")
        let transcription = HangingTranscriptionProvider(hangIn: .poll)
        let summary = FakeSummaryProvider(result: .success(SummaryResult(summaryText: "", topics: [], decisions: [], actionItems: [])))
        let processor = MeetingProcessor(modelContext: context, transcriptionProvider: transcription, summaryProvider: summary, notifier: { _, _ in })

        await processor.cancelAndDelete(meeting)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 0)
    }

}

// MARK: - Test doubles

/// Provider yang sengaja macet di satu langkah sampai dibatalkan, meniru jaringan/server yang tidak membalas.
private final class HangingTranscriptionProvider: TranscriptionProvider {
    enum Step { case submit, poll }
    let hangIn: Step
    private(set) var submitStarted = false
    private(set) var pollStarted = false
    private(set) var cancelledKeys: [String] = []
    private var submitContinuation: CheckedContinuation<String, Error>?

    init(hangIn: Step) { self.hangIn = hangIn }

    func submit(audioFileURL: URL, options: TranscriptionOptions) async throws -> String {
        submitStarted = true
        guard hangIn == .submit else { return "job-hang" }
        return try await withCheckedThrowingContinuation { submitContinuation = $0 }
    }

    func pollUntilComplete(jobId: String) async throws -> TranscriptResult {
        pollStarted = true
        try await Task.sleep(for: .seconds(60))
        throw TranscriptionError.unknown("tidak seharusnya selesai")
    }

    func deleteTranscript(jobId: String) async {}

    func cancelUpload(key: String) {
        cancelledKeys.append(key)
        submitContinuation?.resume(throwing: TranscriptionError.network("dibatalkan"))
        submitContinuation = nil
    }
}

private final class FakeTranscriptionProvider: TranscriptionProvider {
    var submitResult: Result<String, Error>
    var pollResult: Result<TranscriptResult, Error>
    var onSubmit: (() -> Void)?

    init(submitResult: Result<String, Error>, pollResult: Result<TranscriptResult, Error>, onSubmit: (() -> Void)? = nil) {
        self.submitResult = submitResult
        self.pollResult = pollResult
        self.onSubmit = onSubmit
    }

    var lastOptions: TranscriptionOptions?

    func submit(audioFileURL: URL, options: TranscriptionOptions) async throws -> String {
        lastOptions = options
        onSubmit?()
        return try submitResult.get()
    }

    var pollCount = 0
    var onPoll: ((Int) -> Void)?

    func pollUntilComplete(jobId: String) async throws -> TranscriptResult {
        pollCount += 1
        onPoll?(pollCount)
        return try pollResult.get()
    }

    var deleteCallCount = 0
    func deleteTranscript(jobId: String) async {
        deleteCallCount += 1
    }
}

private final class FakeSummaryProvider: SummaryProvider {
    var result: Result<SummaryResult, Error>

    init(result: Result<SummaryResult, Error>) {
        self.result = result
    }

    var callCount = 0

    func summarize(_ input: SummaryInput) async throws -> SummaryResult {
        callCount += 1
        return try result.get()
    }
}
