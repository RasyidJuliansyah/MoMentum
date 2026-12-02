import XCTest
@testable import MoMentum

/// Siklus hidup Live Activity rekaman, dengan klien tiruan (tanpa ActivityKit sungguhan).
final class RecordingActivityControllerTests: XCTestCase {
    private var input = RecordingActivityInput(phase: .recording, elapsed: 0, levels: [])

    private func makeController(client: FakeActivityClient, interval: Duration = .milliseconds(20)) -> RecordingActivityController {
        RecordingActivityController(client: client, interval: interval, input: { [unowned self] in self.input })
    }

    /// Batang yang diharapkan untuk level mentah tertentu (kurva sama dengan layar rekam).
    private static func bar(_ raw: Double) -> UInt8 {
        UInt8((WaveformCurve.expand(raw) * 255).rounded())
    }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testBeginStartsActivityOnceWithEmptyBars() {
        let client = FakeActivityClient()
        let controller = makeController(client: client)

        controller.begin()
        controller.begin()
        defer { controller.cancelForTesting() }

        XCTAssertEqual(client.started.count, 1, "Dua kali begin tidak membuat dua kartu")
        XCTAssertEqual(client.started[0].levels, RecordingActivityState.emptyBars())
        XCTAssertTrue(controller.isActive)
    }

    func testRecordingTickUpdatesWithPeakOfNewSamplesOnly() async {
        let client = FakeActivityClient()
        let controller = makeController(client: client)
        controller.begin()
        defer { controller.cancelForTesting() }

        input = RecordingActivityInput(phase: .recording, elapsed: 1, levels: [0.2, 0.8, 0.4])
        await waitUntil { client.updates.count >= 1 }
        XCTAssertEqual(client.updates.first?.levels.last, Self.bar(0.8), "Puncak 0,8 dari tiga sampel baru")

        input = RecordingActivityInput(phase: .recording, elapsed: 2, levels: [0.2, 0.8, 0.4, 0.1, 0.3])
        await waitUntil { client.updates.count >= 2 }
        XCTAssertEqual(client.updates.last?.levels.last, Self.bar(0.3), "Hanya sampel sesudah pembaruan sebelumnya: puncak 0,3")
        XCTAssertEqual(client.updates.last?.levels.count, RecordingActivityState.barCount)
    }

    func testPauseSendsOneFrozenUpdateThenStaysQuietUntilResume() async {
        let client = FakeActivityClient()
        let controller = makeController(client: client)
        controller.begin()
        defer { controller.cancelForTesting() }

        input = RecordingActivityInput(phase: .paused, elapsed: 30, levels: [0.5])
        await waitUntil { client.updates.count >= 1 }
        try? await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(client.updates.count, 1, "Timer sistem berhenti sendiri; tidak perlu pembaruan berulang saat jeda")
        XCTAssertTrue(client.updates[0].isPaused)
        XCTAssertNotNil(client.updates[0].pausedAt)

        input = RecordingActivityInput(phase: .recording, elapsed: 30, levels: [0.5, 0.6])
        await waitUntil { client.updates.count >= 2 }
        XCTAssertFalse(client.updates[1].isPaused)
        XCTAssertNil(client.updates[1].pausedAt)
    }

    func testFinishedRecordingEndsActivityAndStopsLoop() async {
        let client = FakeActivityClient()
        let controller = makeController(client: client)
        controller.begin()

        input = RecordingActivityInput(phase: .stopped, elapsed: 90, levels: [])
        await waitUntil { client.endCount >= 1 }

        XCTAssertEqual(client.endCount, 1)
        XCTAssertFalse(controller.isActive)
    }

    func testDisabledActivitiesDoNothingAndDoNotCrash() {
        let client = FakeActivityClient()
        client.enabled = false
        let controller = makeController(client: client)

        controller.begin()

        XCTAssertTrue(client.started.isEmpty)
        XCTAssertFalse(controller.isActive)
    }

    func testStartFailureLeavesRecordingUntouched() {
        let client = FakeActivityClient()
        client.startError = NSError(domain: "ActivityKit", code: 1)
        let controller = makeController(client: client)

        controller.begin()

        XCTAssertFalse(controller.isActive, "Gagal membuat kartu tidak boleh mengganggu rekaman")
        XCTAssertTrue(client.updates.isEmpty)
    }

    func testEndOrphansAsksClientToCloseLeftoverCards() async {
        let client = FakeActivityClient()
        await makeController(client: client).endOrphans()
        XCTAssertEqual(client.orphanEndCount, 1)
    }
}

nonisolated final class FakeActivityClient: RecordingActivityClient, @unchecked Sendable {
    var enabled = true
    var startError: Error?
    private(set) var started: [RecordingActivityAttributes.ContentState] = []
    private(set) var updates: [RecordingActivityAttributes.ContentState] = []
    private(set) var endCount = 0
    private(set) var orphanEndCount = 0

    var isEnabled: Bool { enabled }
    func start(_ state: RecordingActivityAttributes.ContentState) throws {
        if let startError { throw startError }
        started.append(state)
    }
    func update(_ state: RecordingActivityAttributes.ContentState) async { updates.append(state) }
    func end() async { endCount += 1 }
    func endOrphans() async { orphanEndCount += 1 }
}
