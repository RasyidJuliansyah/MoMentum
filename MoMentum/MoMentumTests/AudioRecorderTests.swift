import XCTest
import SwiftData
@testable import MoMentum

// L2.2: AudioRecorder — transisi state, pergantian segmen durasi pendek, penanda di waktu audio.
final class AudioRecorderTests: XCTestCase {

    private func makeInMemoryContext() throws -> ModelContext {
        let schema = Schema([Meeting.self, Segment.self, Utterance.self, ActionItem.self, Speaker.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])
        return ModelContext(container)
    }

    func testStateTransitionsIdleRecordingPausedFinished() throws {
        let context = try makeInMemoryContext()
        let recorder = AudioRecorder(modelContext: context, segmentDuration: 60)

        XCTAssertEqual(recorder.state, .idle)

        recorder.start(title: "Daily Standup", agenda: nil, glossaryTerms: [])
        XCTAssertEqual(recorder.state, .recording)
        XCTAssertNotNil(recorder.meeting)
        XCTAssertNil(recorder.meeting?.endedAt, "endedAt nil selama rekaman belum ditutup")

        recorder.pause(reason: .phoneCall)
        XCTAssertEqual(recorder.state, .paused(.phoneCall))

        recorder.resume()
        XCTAssertEqual(recorder.state, .recording)

        recorder.stop()
        XCTAssertEqual(recorder.state, .finished)
        XCTAssertNotNil(recorder.meeting?.endedAt)
    }

    // MARK: - Hapus rekaman (tombol Hapus di sheet simpan)

    private func segmentFiles(of meeting: Meeting) -> [URL] {
        meeting.segments.map { AudioRecorder.segmentsDirectory().appendingPathComponent($0.fileName) }
    }

    func testDiscardAfterStopRemovesMeetingAndAudioAndResetsRecorder() throws {
        let context = try makeInMemoryContext()
        let recorder = AudioRecorder(modelContext: context, segmentDuration: 60)
        recorder.start(title: "Salah mulai", agenda: nil, glossaryTerms: [])
        recorder.mark()
        let meeting = try XCTUnwrap(recorder.meeting)
        let files = segmentFiles(of: meeting)
        recorder.pause() // seperti tombol Stop: perekam dijeda, sheet simpan terbuka
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }, "File segmen ada sebelum dihapus")

        recorder.discard()

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 0, "Meeting tidak boleh tersisa di Riwayat")
        XCTAssertTrue(files.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) }, "Audio rekaman ikut terhapus")
        XCTAssertEqual(recorder.state, .idle)
        XCTAssertNil(recorder.meeting)
        XCTAssertEqual(recorder.elapsed, 0)
        XCTAssertTrue(recorder.markers.isEmpty)
        XCTAssertTrue(recorder.levels.isEmpty)
        XCTAssertEqual(recorder.segmentNumber, 1)
    }

    func testDiscardWhileStillRecordingStopsRecorderFirst() throws {
        let context = try makeInMemoryContext()
        let recorder = AudioRecorder(modelContext: context, segmentDuration: 60)
        recorder.start(title: "Masih jalan", agenda: nil, glossaryTerms: [])
        let files = segmentFiles(of: try XCTUnwrap(recorder.meeting))

        recorder.discard()

        XCTAssertEqual(recorder.state, .idle)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 0)
        XCTAssertTrue(files.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    func testRecorderCanStartAgainAfterDiscard() throws {
        let context = try makeInMemoryContext()
        let recorder = AudioRecorder(modelContext: context, segmentDuration: 60)
        recorder.start(title: "Pertama", agenda: nil, glossaryTerms: [])
        recorder.discard()

        recorder.start(title: "Kedua", agenda: nil, glossaryTerms: [])
        defer { recorder.discard() }

        XCTAssertEqual(recorder.state, .recording)
        XCTAssertEqual(recorder.meeting?.title, "Kedua")
    }

    func testDiscardWhenIdleDoesNothing() throws {
        let context = try makeInMemoryContext()
        let existing = Meeting(title: "Rekaman lama")
        context.insert(existing)
        let recorder = AudioRecorder(modelContext: context, segmentDuration: 60)

        recorder.discard()

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 1, "Tidak menyentuh meeting lain")
    }

    func testMarkOnlyRecordsWhileRecording() throws {
        let context = try makeInMemoryContext()
        let recorder = AudioRecorder(modelContext: context, segmentDuration: 60)

        recorder.mark() // state masih idle, diabaikan
        XCTAssertEqual(recorder.markers, [])

        recorder.start(title: "Retro", agenda: nil, glossaryTerms: [])
        recorder.mark()
        XCTAssertEqual(recorder.markers.count, 1)
        XCTAssertEqual(recorder.meeting?.markerOffsets, recorder.markers, "penanda tersinkron ke Meeting dalam waktu audio")

        recorder.pause()
        recorder.mark() // dijeda, diabaikan
        XCTAssertEqual(recorder.markers.count, 1)
    }

    func testSegmentAdvancesAfterShortDuration() throws {
        let context = try makeInMemoryContext()
        let recorder = AudioRecorder(modelContext: context, segmentDuration: 0.5)

        recorder.start(title: "Sprint Planning", agenda: nil, glossaryTerms: [])
        XCTAssertEqual(recorder.segmentNumber, 1)
        XCTAssertEqual(recorder.meeting?.segments.count, 1)

        let expectation = expectation(description: "pergantian segmen")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 2)

        XCTAssertGreaterThanOrEqual(recorder.segmentNumber, 2, "segmen bertambah setelah durasi pendek terlampaui")
        XCTAssertGreaterThanOrEqual(recorder.meeting?.segments.count ?? 0, 2)

        recorder.stop()
        let indices = recorder.meeting?.segments.sorted(by: { $0.index < $1.index }).map(\.index) ?? []
        XCTAssertEqual(indices, Array(0..<indices.count), "index segmen berurutan dari 0")
    }

    func testStopFromPausedFinishesRecording() throws {
        let context = try makeInMemoryContext()
        let recorder = AudioRecorder(modelContext: context, segmentDuration: 60)

        recorder.start(title: "Weekly Sync", agenda: nil, glossaryTerms: [])
        recorder.pause()
        recorder.stop()

        XCTAssertEqual(recorder.state, .finished)
        XCTAssertNotNil(recorder.meeting?.endedAt)
    }
}
