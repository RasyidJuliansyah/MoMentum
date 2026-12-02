import ActivityKit
import Foundation

/// Foto keadaan perekam pada satu saat; dibaca controller tiap pembaruan.
struct RecordingActivityInput: Equatable {
    enum Phase: Equatable { case recording, paused, stopped }
    var phase: Phase
    var elapsed: TimeInterval
    /// Level 0...1 sejak rekaman mulai, terbaru di akhir (`AudioRecorder.levels`).
    var levels: [Double]
}

/// Pembungkus ActivityKit, dipisah supaya controller bisa dites tanpa Live Activity sungguhan.
nonisolated protocol RecordingActivityClient: Sendable {
    /// `false` kalau pengguna mematikan Live Activity untuk MoMentum di Pengaturan iPhone.
    var isEnabled: Bool { get }
    func start(_ state: RecordingActivityAttributes.ContentState) throws
    func update(_ state: RecordingActivityAttributes.ContentState) async
    func end() async
    /// Akhiri kartu sisa (mis. app dihentikan paksa saat merekam).
    func endOrphans() async
}

/// Mengatur kartu rekaman di layar kunci dan Dynamic Island. Rekaman adalah prioritas pertama: semua
/// kegagalan di sini hanya dicatat di log, tidak pernah dilempar ke perekam.
///
/// Gelombang adalah riwayat batang yang bergeser: tiap `interval`, satu batang baru (puncak sampel sejak
/// pembaruan terakhir) masuk dari kanan. Durasi dihitung timer sistem, jadi tidak memakai jatah pembaruan.
@Observable
final class RecordingActivityController {
    private(set) var isActive = false

    private let client: RecordingActivityClient
    private let interval: Duration
    private let input: () -> RecordingActivityInput
    private var task: Task<Void, Never>?
    private var bars = RecordingActivityState.emptyBars()
    private var consumedLevels = 0
    private var lastSentPaused = false

    init(client: RecordingActivityClient, interval: Duration, input: @escaping () -> RecordingActivityInput) {
        self.client = client
        self.interval = interval
        self.input = input
    }

    /// Dipanggil sesudah rekaman dimulai (app sedang foreground, syarat ActivityKit).
    func begin() {
        guard task == nil else { return }
        guard client.isEnabled else {
            Log.lifecycle.info("live activity: dimatikan di Pengaturan iPhone, dilewati")
            return
        }
        bars = RecordingActivityState.emptyBars()
        consumedLevels = 0
        lastSentPaused = false
        let first = input()
        do {
            try client.start(RecordingActivityState.make(bars: bars, elapsed: first.elapsed, isPaused: false, now: .now))
        } catch {
            Log.lifecycle.error("live activity: gagal dimulai: \(error.localizedDescription)")
            return
        }
        isActive = true
        Log.lifecycle.info("live activity: dimulai, interval \(interval)")
        task = Task { await run() }
    }

    func endOrphans() async {
        await client.endOrphans()
    }

    /// Hanya untuk tes: hentikan loop tanpa mengakhiri kartu.
    func cancelForTesting() {
        task?.cancel()
        task = nil
        isActive = false
    }

    private func run() async {
        var updates = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: interval)
            if Task.isCancelled { return }
            let snapshot = input()
            switch snapshot.phase {
            case .stopped:
                await client.end()
                isActive = false
                task = nil
                Log.lifecycle.info("live activity: diakhiri setelah \(updates) pembaruan")
                return
            case .paused:
                // Timer sistem berhenti di `pausedAt`; satu pembaruan cukup sampai rekaman dilanjutkan.
                if !lastSentPaused {
                    lastSentPaused = true
                    await client.update(RecordingActivityState.make(bars: bars, elapsed: snapshot.elapsed, isPaused: true, now: .now))
                    updates += 1
                }
            case .recording:
                lastSentPaused = false
                if snapshot.levels.count < consumedLevels { consumedLevels = 0 }
                let fresh = snapshot.levels[consumedLevels...]
                consumedLevels = snapshot.levels.count
                RecordingActivityState.append(RecordingActivityState.peak(of: fresh), to: &bars)
                await client.update(RecordingActivityState.make(bars: bars, elapsed: snapshot.elapsed, isPaused: false, now: .now))
                updates += 1
            }
        }
    }
}

nonisolated final class SystemRecordingActivityClient: RecordingActivityClient, @unchecked Sendable {
    private let lock = NSLock()
    private var activity: Activity<RecordingActivityAttributes>?

    var isEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func start(_ state: RecordingActivityAttributes.ContentState) throws {
        let created = try Activity.request(
            attributes: RecordingActivityAttributes(),
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
        )
        lock.withLock { activity = created }
    }

    func update(_ state: RecordingActivityAttributes.ContentState) async {
        let current = lock.withLock { activity }
        await current?.update(ActivityContent(state: state, staleDate: nil))
    }

    func end() async {
        let current = lock.withLock { () -> Activity<RecordingActivityAttributes>? in
            defer { activity = nil }
            return activity
        }
        await current?.end(nil, dismissalPolicy: .immediate)
    }

    func endOrphans() async {
        for leftover in Activity<RecordingActivityAttributes>.activities {
            await leftover.end(nil, dismissalPolicy: .immediate)
        }
    }
}

extension RecordingActivityController {
    /// Controller untuk app: membaca `AudioRecorder` tiap `interval`. Laju bisa diubah lewat `UserDefaults`
    /// (`liveActivityIntervalMs`) untuk pengukuran di perangkat (spike S0.2); bawaan 1 detik.
    static func make(for recorder: AudioRecorder, defaults: UserDefaults = .standard) -> RecordingActivityController {
        let milliseconds = defaults.integer(forKey: AppDefaultsKey.liveActivityIntervalMs)
        let interval: Duration = .milliseconds(milliseconds > 0 ? milliseconds : RecordingConstants.liveActivityIntervalMs)
        return RecordingActivityController(client: SystemRecordingActivityClient(), interval: interval) {
            let phase: RecordingActivityInput.Phase = switch recorder.state {
            case .recording: .recording
            case .paused: .paused
            case .idle, .finished: .stopped
            }
            return RecordingActivityInput(phase: phase, elapsed: recorder.elapsed, levels: recorder.levels)
        }
    }
}

enum AppDefaultsKey {
    static let liveActivityIntervalMs = "liveActivityIntervalMs"
}
