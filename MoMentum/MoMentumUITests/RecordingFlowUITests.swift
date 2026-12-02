import XCTest

/// Alur rekam dari Beranda: rekam → tandai → jeda → stop → sheet simpan → batal → stop → simpan.
/// Memakai `AudioRecorder` asli. Dengan `-uiTestData`, izin mikrofon dilewati dan database in-memory.
final class RecordingFlowUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testRecordStopSaveFlow() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-hasCompletedOnboarding", "YES", "-userName", "Rasyid", "-uiTestData", "empty"]
        app.launch()

        attach(app, "01-beranda")

        app.buttons["Mulai merekam"].tap()
        let stopButton = app.buttons["Stop"]
        XCTAssertTrue(stopButton.waitForExistence(timeout: 5))
        sleep(2)

        app.buttons["Tandai"].tap()
        sleep(1)
        attach(app, "02-merekam")

        app.buttons["Jeda"].tap()
        XCTAssertTrue(app.buttons["Lanjut"].waitForExistence(timeout: 2))
        attach(app, "02-dijeda")

        stopButton.tap()
        XCTAssertTrue(app.staticTexts["Simpan rekaman"].waitForExistence(timeout: 5))
        attach(app, "03-simpan-rekaman")

        app.buttons["Batal"].tap()
        XCTAssertTrue(app.buttons["Lanjut"].waitForExistence(timeout: 5), "Batal harus kembali ke layar rekam dalam keadaan dijeda")

        stopButton.tap()
        XCTAssertTrue(app.buttons["Simpan & proses"].waitForExistence(timeout: 5))
        app.buttons["Simpan & proses"].tap()

        // Setelah simpan, Riwayat terbuka dan meeting baru ada di sana.
        XCTAssertTrue(app.navigationBars["Riwayat"].waitForExistence(timeout: 5), "Setelah simpan, Riwayat terbuka")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Meeting '")).firstMatch.waitForExistence(timeout: 5))
        attach(app, "04-riwayat-setelah-simpan")
    }

    @MainActor
    func testDiscardRecordingFromSaveSheet() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-hasCompletedOnboarding", "YES", "-userName", "Rasyid", "-uiTestData", "empty"]
        app.launch()

        app.buttons["Mulai merekam"].tap()
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5))
        sleep(2)
        app.buttons["Stop"].tap()
        XCTAssertTrue(app.staticTexts["Simpan rekaman"].waitForExistence(timeout: 5))
        attach(app, "03-simpan-rekaman-ada-hapus")

        // Batal di konfirmasi: rekaman tetap ada, sheet masih terbuka.
        app.buttons["Hapus"].tap()
        XCTAssertTrue(app.alerts["Hapus rekaman ini?"].waitForExistence(timeout: 3))
        attach(app, "03-konfirmasi-hapus")
        app.alerts.buttons["Batal"].tap()
        XCTAssertTrue(app.staticTexts["Simpan rekaman"].waitForExistence(timeout: 3), "Batal konfirmasi tidak menghapus apa pun")

        // Hapus: kembali ke Beranda dan Riwayat tetap kosong.
        app.buttons["Hapus"].tap()
        XCTAssertTrue(app.alerts["Hapus rekaman ini?"].waitForExistence(timeout: 3))
        app.alerts.buttons["Hapus"].tap()
        XCTAssertTrue(app.buttons["Mulai merekam"].waitForExistence(timeout: 5), "Setelah dihapus, kembali ke Beranda")

        app.tabBars.buttons["Riwayat"].tap()
        XCTAssertTrue(app.staticTexts["Belum ada meeting"].waitForExistence(timeout: 5), "Rekaman yang dihapus tidak masuk Riwayat")
        attach(app, "04-riwayat-kosong-setelah-hapus")
    }

    @MainActor
    func testContextFromHomeIsUsedInRecording() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-hasCompletedOnboarding", "YES", "-uiTestData", "empty"]
        app.launch()

        app.buttons["Isi judul, agenda & istilah dulu"].tap()
        let titleField = app.textFields["Judul meeting"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 5))
        titleField.tap()
        titleField.typeText("Weekly Sync Product")
        attach(app, "konteks-meeting")
        app.buttons["Simpan"].tap()

        XCTAssertTrue(app.buttons["Weekly Sync Product"].waitForExistence(timeout: 5))
        app.buttons["Mulai merekam"].tap()
        XCTAssertTrue(app.staticTexts["Weekly Sync Product"].waitForExistence(timeout: 5))
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
