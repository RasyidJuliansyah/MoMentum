import UIKit

/// Menerima event iOS yang tidak punya padanan SwiftUI.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// iOS membangunkan app saat upload background selesai (app sudah di belakang atau dihentikan sistem).
    /// Hasilnya disimpan `BackgroundAudioUploader`; proses lanjut saat `MeetingProcessor` berjalan lagi.
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == BackgroundAudioUploader.sessionIdentifier else {
            completionHandler()
            return
        }
        BackgroundAudioUploader.shared.handleEventsForBackgroundSession(completionHandler: completionHandler)
    }
}
