import AVFoundation
import SwiftData
import XCTest
@testable import MoMentum

/// L3.3: impor file rekaman dari luar app. Semua audio di tes ini sintetis (hening), bukan rekaman orang.
final class AudioImporterTests: XCTestCase {
    private var created: [URL] = []

    override func tearDown() {
        created.forEach { try? FileManager.default.removeItem(at: $0) }
        created = []
        super.tearDown()
    }

    private func makeContext() throws -> ModelContext {
        let schema = Schema([Meeting.self, Segment.self, Utterance.self, ActionItem.self, Speaker.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return ModelContext(try ModelContainer(for: schema, configurations: [config]))
    }

    private func tempURL(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        created.append(url)
        return url
    }

    private func writeAAC(named name: String = "Rapat Mingguan.m4a", seconds: Double = 1.5) throws -> URL {
        let url = tempURL(name)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
        ])
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let frames = AVAudioFrameCount(16_000 * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        try file.write(from: buffer)
        return url
    }

    private func writeWAV(named name: String = "Memo.wav", seconds: Double = 1.0) throws -> URL {
        let url = tempURL(name)
        let sampleRate: UInt32 = 8_000
        let dataSize = UInt32(Double(sampleRate) * seconds) * 2
        var header = Data()
        header.append(contentsOf: Array("RIFF".utf8))
        header.append(contentsOf: withUnsafeBytes(of: UInt32(36 + dataSize).littleEndian, Array.init))
        header.append(contentsOf: Array("WAVEfmt ".utf8))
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
        return url
    }

    private func segmentFile(of meeting: Meeting) -> URL {
        AudioRecorder.segmentsDirectory().appendingPathComponent(meeting.segments[0].fileName)
    }

    // MARK: - Berhasil

    func testImportM4ACreatesRecordedMeetingWithOneSegmentAndCopiedFile() async throws {
        let context = try makeContext()
        let source = try writeAAC(seconds: 1.5)

        let meeting = try await AudioImporter.importFile(at: source, into: context)
        defer { try? FileManager.default.removeItem(at: segmentFile(of: meeting)) }

        XCTAssertEqual(meeting.source, .imported)
        XCTAssertEqual(meeting.status, .recorded)
        XCTAssertEqual(meeting.durationSeconds, 1.5, accuracy: 0.2)
        XCTAssertNotNil(meeting.endedAt, "Meeting impor sudah 'ditutup', bukan rekaman yang menggantung")
        XCTAssertTrue(meeting.markerOffsets.isEmpty)
        XCTAssertEqual(meeting.segments.count, 1)
        XCTAssertEqual(meeting.segments[0].index, 0)
        XCTAssertEqual(meeting.segments[0].durationSeconds, 1.5, accuracy: 0.2)
        XCTAssertEqual(try Data(contentsOf: segmentFile(of: meeting)), try Data(contentsOf: source), "Salinan utuh, tanpa enkode ulang")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path), "File asli tidak disentuh")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 1)
    }

    func testImportWAVWorksToo() async throws {
        let context = try makeContext()
        let meeting = try await AudioImporter.importFile(at: try writeWAV(seconds: 1.0), into: context)
        defer { try? FileManager.default.removeItem(at: segmentFile(of: meeting)) }

        XCTAssertEqual(meeting.durationSeconds, 1.0, accuracy: 0.2)
        XCTAssertEqual(segmentFile(of: meeting).pathExtension, "wav")
    }

    func testDefaultTitleComesFromFileNameWithoutExtension() async throws {
        let context = try makeContext()
        let source = tempURL("x").deletingLastPathComponent().appendingPathComponent("Rapat Mingguan Produk.m4a")
        let real = try writeAAC(named: "tmp.m4a")
        try? FileManager.default.removeItem(at: source)
        try FileManager.default.moveItem(at: real, to: source)
        created.append(source)

        let meeting = try await AudioImporter.importFile(at: source, into: context)
        defer { try? FileManager.default.removeItem(at: segmentFile(of: meeting)) }

        XCTAssertEqual(meeting.title, "Rapat Mingguan Produk")
    }

    func testImportingSameFileTwiceMakesTwoIndependentMeetings() async throws {
        let context = try makeContext()
        let source = try writeAAC()

        let first = try await AudioImporter.importFile(at: source, into: context)
        let second = try await AudioImporter.importFile(at: source, into: context)
        defer {
            try? FileManager.default.removeItem(at: segmentFile(of: first))
            try? FileManager.default.removeItem(at: segmentFile(of: second))
        }

        XCTAssertNotEqual(first.segments[0].fileName, second.segments[0].fileName, "Tiap meeting punya salinan sendiri, hapus satu tidak merusak yang lain")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 2)
    }

    // MARK: - Gagal: tidak boleh meninggalkan meeting atau salinan

    private func segmentFileCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: AudioRecorder.segmentsDirectory().path))?.count ?? 0
    }

    private func assertImportFails(_ source: URL, expected: AudioImportError, capacity: (() -> Int64?)? = nil, file: StaticString = #filePath, line: UInt = #line) async throws {
        let context = try makeContext()
        let before = segmentFileCount()
        do {
            if let capacity {
                _ = try await AudioImporter.importFile(at: source, into: context, availableCapacity: capacity)
            } else {
                _ = try await AudioImporter.importFile(at: source, into: context)
            }
            XCTFail("Harus gagal", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? AudioImportError, expected, file: file, line: line)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Meeting>()), 0, "Tidak ada meeting yatim", file: file, line: line)
        XCTAssertEqual(segmentFileCount(), before, "Salinan setengah jadi dibersihkan", file: file, line: line)
    }

    func testNonAudioFileWithAudioExtensionIsUnsupported() async throws {
        let url = tempURL("palsu.m4a")
        try Data("ini bukan audio".utf8).write(to: url)
        try await assertImportFails(url, expected: .unsupportedFormat)
    }

    func testEmptyFileIsRejected() async throws {
        let url = tempURL("kosong.m4a")
        try Data().write(to: url)
        try await assertImportFails(url, expected: .empty)
    }

    func testZeroDurationAudioIsRejected() async throws {
        try await assertImportFails(try writeWAV(seconds: 0), expected: .empty)
    }

    func testMissingFileIsUnreadable() async throws {
        try await assertImportFails(tempURL("tidak-ada.m4a"), expected: .unreadable)
    }

    func testNotEnoughStorageIsRejectedBeforeCopying() async throws {
        let source = try writeAAC()
        try await assertImportFails(source, expected: .notEnoughSpace, capacity: { 10 })
    }
}
