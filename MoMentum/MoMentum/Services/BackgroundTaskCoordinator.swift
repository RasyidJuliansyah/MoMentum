import Foundation
import BackgroundTasks
#if canImport(UIKit)
import UIKit
#endif

/// D9: app ditutup setelah "Simpan & proses" ditekan, proses tetap lanjut.
/// - `beginBackgroundTask` memberi waktu singkat (biasanya puluhan detik) untuk menyelesaikan
///   langkah yang sedang berjalan saat app pindah ke background.
/// - `BGTaskScheduler` mendaftarkan kelanjutan proses (polling transkripsi, lalu ringkasan)
///   untuk dibangunkan iOS nanti — waktunya ditentukan iOS, tidak bisa dijamin (lihat PRD S
///   "Proses di background": tanpa backend/push, keterlambatan diterima).
enum BackgroundTaskCoordinator {
    /// Harus sama dengan key di `BGTaskSchedulerPermittedIdentifiers`, `Info.plist`.
    static let processingTaskIdentifier = "com.momentum.processing"
    /// App refresh: jendela singkat (±30 detik) yang lebih sering diberikan iOS daripada processing.
    /// Cukup untuk mengecek hasil transkripsi di server dan mengambilnya.
    static let refreshTaskIdentifier = "com.momentum.refresh"

    /// Dipanggil sekali di `MoMentumApp.init` (sebelum scene muncul), sesuai dokumentasi Apple.
    /// `handler` harus menunggu sampai pekerjaan selesai: begitu `setTaskCompleted` dipanggil,
    /// iOS langsung membekukan app lagi.
    static func registerBackgroundTask(handler: @escaping @Sendable () async -> Void) {
        for identifier in [processingTaskIdentifier, refreshTaskIdentifier] {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
                let work = Task {
                    await handler()
                    task.setTaskCompleted(success: !Task.isCancelled)
                }
                task.expirationHandler = {
                    work.cancel()
                }
            }
        }
    }

    /// Dipanggil saat app ke background dan masih ada meeting `.queued`/`.processing`, supaya iOS
    /// membangunkan app untuk melanjutkan proses walaupun app tidak dibuka.
    static func scheduleProcessingContinuation() {
        let processing = BGProcessingTaskRequest(identifier: processingTaskIdentifier)
        processing.requiresNetworkConnectivity = true
        try? BGTaskScheduler.shared.submit(processing)

        let refresh = BGAppRefreshTaskRequest(identifier: refreshTaskIdentifier)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 10 * 60)
        try? BGTaskScheduler.shared.submit(refresh)
    }

    #if canImport(UIKit)
    /// Membungkus satu langkah proses dengan `beginBackgroundTask`/`endBackgroundTask`, supaya
    /// langkah yang sedang berjalan (mis. upload) sempat selesai saat user menutup app.
    /// Build setting project default `@MainActor` (lihat PLAN-logic.md bagian A), jadi
    /// `UIApplication.shared` boleh diakses langsung tanpa `await` tambahan di sini.
    @MainActor
    static func withBackgroundTask<T>(_ body: () async throws -> T) async rethrows -> T {
        let application = UIApplication.shared
        var taskID: UIBackgroundTaskIdentifier = .invalid
        taskID = application.beginBackgroundTask(withName: "MeetingProcessing") {
            application.endBackgroundTask(taskID)
        }
        defer {
            if taskID != .invalid {
                application.endBackgroundTask(taskID)
            }
        }
        return try await body()
    }
    #else
    static func withBackgroundTask<T>(_ body: () async throws -> T) async rethrows -> T {
        try await body()
    }
    #endif
}
