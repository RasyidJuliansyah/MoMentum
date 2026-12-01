import XCTest
@testable import MoMentum

/// Log ke file di dalam app, supaya penyebab upload gagal bisa dibaca tanpa Console.app.
final class DiagnosticFileTests: XCTestCase {
    private func makeURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("diag-\(UUID().uuidString).log")
    }

    func testAppendWritesOneLinePerEntryWithCategoryAndLevel() throws {
        let url = makeURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let file = DiagnosticFile(url: url)

        file.append(category: "merge", level: "INFO", message: "merge mulai")
        file.append(category: "transfer", level: "ERROR", message: "kode -1005")

        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains("INFO merge: merge mulai"), lines[0])
        XCTAssertTrue(lines[1].contains("ERROR transfer: kode -1005"), lines[1])
    }

    func testMultilineMessageStaysOnOneLine() throws {
        let url = makeURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let file = DiagnosticFile(url: url)

        file.append(category: "processing", level: "ERROR", message: "baris satu\nbaris dua")

        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
    }

    func testRotationKeepsFileBelowLimitAndKeepsOneOldCopy() throws {
        let url = makeURL()
        let oldURL = url.appendingPathExtension("old")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: oldURL)
        }
        let file = DiagnosticFile(url: url, maxBytes: 400)

        for index in 0..<30 {
            file.append(category: "t", level: "INFO", message: "entri nomor \(index) dengan teks agak panjang")
        }

        let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        XCTAssertLessThanOrEqual(size, 400 + 200, "File aktif tidak boleh tumbuh tanpa batas")
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldURL.path), "Satu salinan lama disimpan")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("entri nomor 29"), "Entri terbaru selalu ada")
    }
}
