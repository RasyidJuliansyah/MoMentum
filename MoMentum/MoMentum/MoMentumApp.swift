//
//  MoMentumApp.swift
//  MoMentum
//
//  Created by Rasyid Juliansyah on 24/11/26.
//

import SwiftData
import SwiftUI
import os

@main
struct MoMentumApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    var sharedModelContainer: ModelContainer = {
        #if DEBUG
        // UI test: service juga harus memakai database in-memory, bukan data asli di perangkat.
        if let container = UITestSupport.container { return container }
        #endif
        let schema = Schema([
            Meeting.self,
            Segment.self,
            Utterance.self,
            ActionItem.self,
            Speaker.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    private let meetingProcessor: MeetingProcessor
    private let networkMonitor = NetworkMonitor()
    /// Satu perekam untuk seluruh app. Jangan dibuat di `body`: `body` dihitung ulang berkali-kali
    /// dan perekam baru akan memutus rekaman yang sedang berjalan.
    private let audioRecorder: AudioRecorder
    /// Kartu rekaman di layar kunci dan Dynamic Island (Live Activity).
    private let recordingActivity: RecordingActivityController

    init() {
        Log.lifecycle.info("app diluncurkan")
        let context = sharedModelContainer.mainContext
        let processor = MeetingProcessor(
            modelContext: context,
            // Upload lewat background session: tetap jalan saat layar dikunci atau app ditutup.
            transcriptionProvider: AssemblyAITranscriptionProvider(
                uploader: TransportAudioUploader.background,
                // Buat job juga lewat background session, bukan session foreground.
                transport: BackgroundTransfer.shared
            ),
            // Key `sk-ant-` ke Claude (lewat background session juga), key lain ke endpoint OpenAI-compatible.
            summaryProvider: AutoSummaryProvider()
        )
        meetingProcessor = processor
        let recorder = AudioRecorder(modelContext: context)
        audioRecorder = recorder
        let activity = RecordingActivityController.make(for: recorder)
        recordingActivity = activity
        // Kartu sisa dari rekaman yang terputus (app dihentikan paksa) tidak boleh tertinggal di layar kunci.
        Task { await activity.endOrphans() }
        // D5: retensi 30 hari default (lihat AppStorageKey.audioRetentionDays, wilayah UI).
        // Kunci dibaca langsung di sini karena belum ada constant bersama; kalau sesi UI
        // mengubah nama kunci, sesuaikan string di bawah.
        let retentionDays = UserDefaults.standard.object(forKey: "audioRetentionDays") as? Int ?? 30
        AudioRetentionCleaner.deleteExpiredAudio(in: context, retentionDays: retentionDays)
        // L6.2: lanjutan proses dibangunkan iOS lewat BGTaskScheduler (D9). Harus didaftarkan
        // sebelum scene muncul (dokumentasi Apple), jadi di sini, bukan di `.task` view.
        BackgroundTaskCoordinator.registerBackgroundTask {
            await processor.resumeUnfinished()
            // Jangan lapor selesai ke iOS sebelum pekerjaannya selesai (atau waktu habis).
            await processor.waitUntilIdle()
        }
        // Upload/ringkasan selesai saat app di belakang: iOS membangunkan app sebentar. Lanjutkan proses
        // supaya MoM tersimpan dan notifikasi "MoM siap" terkirim tanpa menunggu app dibuka.
        NotificationCenter.default.addObserver(forName: .backgroundTransferCompleted, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { processor.resumeUnfinished() }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(audioRecorder)
                .environment(recordingActivity)
                .environment(meetingProcessor)
                .environment(networkMonitor)
        }
        .modelContainer(sharedModelContainer)
        .onChange(of: scenePhase) { _, phase in
            // Pasangan dengan log merge/upload: menunjukkan apakah gagal terjadi setelah app ke background.
            Log.lifecycle.info("scenePhase: \(String(describing: phase))")
        }
    }
}
