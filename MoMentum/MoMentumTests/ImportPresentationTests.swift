import XCTest
@testable import MoMentum

/// Teks yang tampil di sheet impor (layar 17).
final class ImportPresentationTests: XCTestCase {
    func testSubtitleShowsDurationAndSize() {
        XCTAssertEqual(ImportRecordingSummary.subtitle(duration: 7_080, bytes: 112_000_000), "1j 58m • 112 MB")
        XCTAssertEqual(ImportRecordingSummary.subtitle(duration: 2_520, bytes: 1_200_000_000), "42m • 1,2 GB")
    }

    func testSubtitleShowsSecondsForShortFiles() {
        XCTAssertEqual(ImportRecordingSummary.subtitle(duration: 45, bytes: 700_000), "45 dtk • 1 MB")
    }

    func testEveryImportErrorHasUserMessageInIndonesian() {
        let errors: [AudioImportError] = [.unreadable, .unsupportedFormat, .empty, .notEnoughSpace, .copyFailed("disk penuh")]
        for error in errors {
            XCTAssertFalse(error.userMessage.isEmpty)
        }
        XCTAssertTrue(AudioImportError.copyFailed("disk penuh").userMessage.contains("disk penuh"))
    }
}
