import UIKit

/// Menerima event iOS yang tidak punya padanan SwiftUI.
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// iOS membangunkan app saat upload background selesai (app sudah di belakang atau dihentikan sistem).
    /// Hasilnya disimpan `BackgroundTransfer`, lalu proses meeting dilanjutkan (lihat `MoMentumApp`).
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == BackgroundTransfer.sessionIdentifier else {
            completionHandler()
            return
        }
        BackgroundTransfer.shared.handleEventsForBackgroundSession(completionHandler: completionHandler)
    }
}
